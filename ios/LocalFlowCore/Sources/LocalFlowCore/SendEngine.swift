import Foundation

public struct PreparedFile: Sendable {
    public let file: URL
    public let suggestedName: String?
    public init(file: URL, suggestedName: String?) { self.file = file; self.suggestedName = suggestedName }
}

/// Where the files come from: the photo library, the pickers, the share sheet.
public protocol ItemSource: Sendable {
    /// Puts a copy of the item into `folder`, under a name no other item has. Without `mayDownload` it throws
    /// `OnlyInCloud` for something that is not on the phone.
    func prepare(_ item: SendItem, into folder: URL, mayDownload: Bool) async throws -> PreparedFile
}

public struct OnlyInCloud: Error { public init() {} }

public enum StopReason: Sendable, Equatable { case byPerson, declined, noAnswer, noSpace, unreachable, relaunched }

public struct SendProgress: Sendable, Equatable {
    public enum Phase: Sendable, Equatable { case idle, preparing, waitingForApproval, sending, reconnecting, stopped(StopReason), finished, signedOut }
    public var phase = Phase.idle
    public var total = 0, prepared = 0, sent = 0, failed = 0, needsReselect = 0
    /// Not on the phone, or slow to load; they come last.
    public var late = 0
    /// Taken out on the PC; they do not count in `total`.
    public var canceled = 0
    /// The phone is too full to go on.
    public var isPhoneFull = false
    public var bytesSent: Int64 = 0
    /// nil as long as some sizes are not known.
    public var bytesTotal: Int64?

    public init() {}

    /// Chosen, and not on the PC (yet).
    public var missing: Int { total + canceled - sent }
    /// Over, and every chosen file is on the PC.
    public var isComplete: Bool { phase == .finished && sent > 0 && missing == 0 }
}

/// A file on its way, with the bytes that have left the phone.
public struct Upload: Sendable, Equatable, Identifiable {
    public var item: SendItem
    public var sent: Int64
    public var id: UUID { item.id }
    public init(item: SendItem, sent: Int64) { self.item = item; self.sent = sent }
}

/// Sends files to the PC: prepares, offers and uploads at the same time, picks up after a lost connection,
/// and counts a file as sent only when the PC said so.
public actor SendEngine {
    public struct Timing: Sendable {
        /// What a second lasts when waiting after an error; shorter in tests.
        public var second = 1.0
        public var tick = 0.5
        public var approvalPoll = 0.7
        public var approvalTries = 180
        public var slowAfter = 15.0
        public var stuckAfter = 60.0
        public var stopLimit = 1.5
        public var save = 1.0
        /// Bytes of copies waiting on the phone: enough to keep the Wi-Fi busy, not enough to fill the phone.
        public var aheadLimit: Int64 = 1_500_000_000
        public init() {}
    }

    private static let parallel = 4
    private static let minimumFreeSpace: Int64 = 500_000_000
    private static let maxRounds = 4

    public nonisolated let progress: AsyncStream<SendProgress>
    private let report: AsyncStream<SendProgress>.Continuation
    private let link: any PCLink
    private let prepared: URL
    private let planner: OfferPlanner
    private let timing: Timing
    private let freeSpace: @Sendable () -> Int64
    private let ledger: SendLedger
    private let library: (any ItemSource)?
    private let record: SentRecord?
    private let arrived: @Sendable (SendItem) -> Void

    private enum Halt { case stopped(StopReason), signedOut }
    private var halt: Halt?
    private var sources: [UUID: any ItemSource] = [:]
    private var numbers: [UUID: Int] = [:]
    private var loading: Set<UUID> = [], slow: Set<UUID> = []
    private var isHeld = false, isFull = false
    private var preparing: [UUID: (number: Int, task: Task<Void, Never>)] = [:]
    private var loads = 0
    private var uploading: [UUID: Task<Void, Never>] = [:]
    private var reconnecting: Set<UUID> = []
    private var bytes: [UUID: Int64] = [:]
    private var offering: Task<Void, Never>?
    private var pendingOffer: String?
    private var settling: Task<Void, Never>?
    private var heartbeat: Task<Void, Never>?
    private var saving: Task<Void, Never>?
    private var pcAsks = false
    /// Nobody answered the last question. What was accepted before still goes; then the send stops.
    private var isUnanswered = false
    private var offersMade = 0
    private var startedAt = Date()
    private var firstReadyAt: Date?
    private var measured = 0

    /// `folder` holds the prepared copies and the record of the send.
    public init(link: any PCLink, folder: URL, planner: OfferPlanner = OfferPlanner(), timing: Timing = Timing(), library: (any ItemSource)? = nil, record: SentRecord? = nil,
                arrived: @escaping @Sendable (SendItem) -> Void = { _ in }, freeSpace: @escaping @Sendable () -> Int64 = { .max }) throws {
        self.link = link
        self.planner = planner
        self.timing = timing
        self.freeSpace = freeSpace
        self.library = library
        self.record = record
        self.arrived = arrived
        prepared = folder.appending(path: "prepared")
        try FileManager.default.createDirectory(at: prepared, withIntermediateDirectories: true)
        ledger = SendLedger(file: folder.appending(path: "ledger.json"), preparedFolder: prepared)
        let used = Set(ledger.items.compactMap(\.localFile))
        for name in (try? FileManager.default.contentsOfDirectory(atPath: prepared.path)) ?? [] where !used.contains(name) {
            try? FileManager.default.removeItem(at: prepared.appending(path: name)) // left over from a stop or a crash
        }
        (progress, report) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        if ledger.items.contains(where: { $0.state != .sent && $0.state != .canceled }) { halt = .stopped(.relaunched) }
    }

    // MARK: - what the app calls

    /// `source` prepares these items; without one they come from `library`.
    public func start(_ new: [SendItem], source: (any ItemSource)?) {
        let batch = UUID()
        if ledger.count(.open) == 0 {
            // with photos that had to be chosen again the same send goes on
            if ledger.count(.needsReselect) == 0 { ledger.remove { $0.state == .sent || $0.state == .canceled } }
            offersMade = 0
            startedAt = Date()
            firstReadyAt = nil
            measured = 0
        }
        // chosen again, or already on its way
        let chosen = Set(new.compactMap(\.assetID))
        ledger.remove { $0.state == .needsReselect && $0.assetID.map(chosen.contains) == true }
        let known = Set(ledger.items.lazy.filter { !$0.state.isFinished }.compactMap(\.key))
        if let source { sources[batch] = source }
        ledger.add(new.lazy.filter { $0.key.map(known.contains) != true }.enumerated().map { i, item in
            var item = item
            item.batch = batch
            numbers[item.id] = i
            return item
        })
        halt = nil
        isUnanswered = false
        pump()
    }

    /// Goes on with everything that has not arrived.
    public func resume() {
        halt = nil
        isUnanswered = false
        offersMade = 0
        pump()
    }

    /// As `resume`, but only for a send that lost the computer: the person may have stopped it in the meantime.
    public func comeBack() {
        if case .stopped(.unreachable)? = halt { resume() }
    }

    public func retryFailed() {
        for item in ledger.all(.failed) {
            ledger.update(item.id) {
                $0.state = $0.localFile != nil ? .prepared : $0.canBePreparedAgain || sources[$0.batch] != nil ? .picked : .needsReselect
                $0.attempts = 0
                $0.rounds = 0
                $0.problem = nil
            }
        }
        resume()
    }

    /// Tells the PC first, so that its answer names what did arrive, then cuts everything.
    public func stop() async {
        halt = .stopped(.byPerson)
        isUnanswered = false
        for load in preparing.values { load.task.cancel() }
        preparing = [:]
        loading = []
        slow = []
        offering?.cancel()
        offering = nil
        settling?.cancel()
        settling = nil
        var offers = Set(ledger.items.filter { !$0.state.isFinished }.compactMap(\.offerID))
        if let pendingOffer { offers.insert(pendingOffer) }
        pendingOffer = nil
        let link = link, limit = timing.stopLimit
        // Uploads end by themselves when the PC drops the offer; what they leave behind is settled below.
        let receipts = await withTaskGroup(of: (String, [Int]?).self) { group in
            for offer in offers { group.addTask { (offer, await Self.limited(limit) { try await link.cancelOffer(id: offer) }) } }
            return await group.reduce(into: [String: [Int]?]()) { $0[$1.0] = .some($1.1) }
        }
        for (offer, rows) in receipts {
            if let rows { settle(offer, saved: rows) } else {
                for item in ledger.items where item.offerID == offer && !item.state.isFinished { ledger.update(item.id) { $0.state = .ambiguous } }
            }
        }
        for task in uploading.values { task.cancel() }
        uploading = [:]
        bytes = [:]
        reconnecting = []
        publish()
        try? ledger.save()
    }

    /// Gives up what has not arrived. What did arrive stays on the PC and in the record. Returns how far it was.
    @discardableResult public func cancelRest() async -> SendProgress {
        await stop()
        let end = snapshot()
        clear()
        return end
    }

    /// Forgets a send that has ended. Prepared copies nobody will send go with it.
    public func clear() {
        guard uploading.isEmpty, offering == nil, settling == nil else { return }
        for item in ledger.items where item.localFile != nil { deletePrepared(item.id) }
        ledger.remove { _ in true }
        halt = nil
        publish()
        try? ledger.save()
    }

    public func items() -> [SendItem] { ledger.items }

    /// The few rows a screen shows.
    public func rows() -> (uploading: [Upload], failed: [SendItem]) {
        (ledger.all(.uploading, limit: 8).map { Upload(item: $0, sent: min(bytes[$0.id] ?? 0, $0.size ?? .max)) }, ledger.all(.failed, limit: 200))
    }
    public func save() { try? ledger.save() }

    // MARK: - the pump: whatever can be done now is started, and every end comes back here

    private var hasWork: Bool { ledger.count(.open) > 0 }

    private func pump() {
        if halt == nil {
            prepareMore()
            offerMore()
            uploadMore()
            settleMore()
            if isUnanswered, !acceptedFilesGoOn { halt = .stopped(.noAnswer) }
        }
        if hasWork { saveSoon() } else { try? ledger.save() } // the end is on disk before anybody sees it: the app may be closed at once
        publish()
        if halt == nil, hasWork, heartbeat == nil {
            heartbeat = Task {
                while halt == nil, hasWork {
                    try? await Task.sleep(for: .seconds(timing.tick))
                    pump()
                }
                heartbeat = nil
            }
        }
    }

    private var acceptedFilesGoOn: Bool {
        let toPrepare = ledger.count(.toPrepare) + ledger.count(.toPrepareLate)
        let onTheirWay = ledger.count(.toUpload) + ledger.count(.uploading) + ledger.count(.ambiguous)
        return onTheirWay > 0 || (toPrepare > 0 && !isStuck)
    }

    /// No more copies can be made, and nothing is on its way that would make room.
    private var isStuck: Bool { isHeld && preparing.isEmpty && ledger.count(.toUpload) + ledger.count(.uploading) == 0 }

    /// What is only in iCloud comes last. Nothing is measured for a question that will not be asked.
    private func nextToPrepare(room: Int64) -> SendItem? {
        let busy = loading.union(slow)
        let kinds: [SendLedger.Kind] = isUnanswered ? [.toPrepare, .toPrepareLate] : [.toPrepare, .toMeasure, .toPrepareLate, .toMeasureLate]
        return kinds.lazy.compactMap { self.ledger.first($0, except: busy, room: room) }.first
    }

    private func prepareMore() {
        isHeld = false
        isFull = false
        while loading.count < Self.parallel {
            guard let item = nextToPrepare(room: freeSpace() - Self.minimumFreeSpace) else {
                isFull = nextToPrepare(room: .max) != nil // what is left does not fit
                isHeld = isFull
                return
            }
            guard let source = sources[item.batch] ?? (item.canBePreparedAgain ? library : nil) else {
                ledger.update(item.id) { $0.state = .needsReselect; $0.offerID = nil; $0.row = nil }
                continue
            }
            let size = item.size ?? 0
            // One file may be bigger than the limit. Copies nobody accepted do not go away by waiting.
            let copies = isUnanswered ? ledger.count(.toUpload) + ledger.count(.uploading) + ledger.count(.ambiguous) : ledger.count(.onDisk)
            let isFirst = copies == 0 && loading.isEmpty && slow.isEmpty
            guard isFirst || ledger.bytesOnDisk + size <= timing.aheadLimit else { isHeld = true; return }
            load(item, from: source, mayDownload: item.isLate)
        }
    }

    private func load(_ item: SendItem, from source: any ItemSource, mayDownload: Bool) {
        let id = item.id, folder = prepared
        loading.insert(id)
        loads += 1
        let number = loads
        preparing[id] = (number, Task {
            do { finished(id, number, .success(try await source.prepare(item, into: folder, mayDownload: mayDownload))) } catch { finished(id, number, .failure(error)) }
        })
        Task {
            try? await Task.sleep(for: .seconds(timing.slowAfter))
            guard preparing[id]?.number == number else { return }
            if slow.count < Self.parallel, loading.remove(id) != nil { slow.insert(id) }
            try? await Task.sleep(for: .seconds(max(0, timing.stuckAfter - timing.slowAfter)))
            guard preparing[id]?.number == number else { return }
            ledger.update(id) { $0.isLate = true }
            pump()
        }
    }

    private func finished(_ id: UUID, _ number: Int, _ result: Result<PreparedFile, Error>) {
        guard preparing[id]?.number == number else { // stopped meanwhile
            // The photo library finishes a copy also after it was canceled. A newer one has the same name.
            if case .success(let late) = result, preparing[id] == nil, ledger[id]?.localFile != late.file.lastPathComponent { try? FileManager.default.removeItem(at: late.file) }
            return
        }
        preparing[id] = nil
        loading.remove(id)
        slow.remove(id)
        guard let item = ledger[id] else { return pump() }
        switch result {
        case .success(let file):
            guard let size = (try? FileManager.default.attributesOfItem(atPath: file.file.path)[.size] as? NSNumber)?.int64Value else {
                ledger.update(id) { $0.state = .failed; $0.problem = "no file"; $0.offerID = nil }
                break
            }
            ledger.update(id) {
                $0.localFile = file.file.lastPathComponent
                if $0.name == nil { $0.name = Names.fileName(suggested: file.suggestedName, loaded: file.file, index: numbers[id] ?? 0) }
                // The PC takes exactly the size it was told. Another size needs another offer.
                if $0.state == .picked || $0.size != size {
                    $0.state = .prepared
                    $0.offerID = nil
                    $0.row = nil
                }
                $0.size = size
            }
            if item.size == nil { measured += 1 }
        case .failure(is OnlyInCloud): ledger.update(id) { $0.isLate = true }
        case .failure(let error):
            ledger.update(id) {
                $0.state = .failed
                $0.offerID = nil
                $0.row = nil
                $0.problem = "\((error as NSError).domain) \((error as NSError).code)"
            }
        }
        pump()
    }

    // MARK: - offers

    private func offerMore() {
        guard offering == nil, !isUnanswered else { return }
        if firstReadyAt == nil, ledger.count(.offerable) > 0 { firstReadyAt = Date() }
        var s = OfferPlanner.Situation()
        s.pcAsks = pcAsks
        s.offersMade = offersMade
        s.ready = ledger.count(.offerable)
        s.toCome = ledger.count(.toMeasure)
        s.toComeLate = ledger.count(.toMeasureLate)
        s.active = isStuck ? 0 : ledger.count(.toPrepare) + ledger.count(.toPrepareLate) + ledger.count(.toUpload) + ledger.count(.uploading)
        s.isHeld = isHeld
        s.waited = firstReadyAt.map { Date().timeIntervalSince($0) } ?? 0
        s.measuredPerSecond = measured >= 5 ? Double(measured) / max(Date().timeIntervalSince(startedAt), 0.001) : nil
        guard planner.shouldOffer(s) else { return }
        let next = ledger.all(.offerable, limit: OfferPlanner.maxFiles)
        let names = Names.uniqueInOffer(next.map(\.place))
        let files = zip(next, names).map { OfferFile(name: $1, size: $0.size ?? 0) }
        offering = Task { await offer(next.map(\.id), files) }
    }

    private func offer(_ ids: [UUID], _ files: [OfferFile]) async {
        var offer: Offer?
        var problem: Halt?
        do {
            var tries = 0
            while offer == nil {
                do { offer = try await link.offer(files) } catch PCError.unreachable where tries < UploadDecider.maxAttempts {
                    tries += 1
                    try await Task.sleep(for: .seconds(Double(min(tries, 5)) * timing.second))
                }
            }
            if offer?.state == .pending { offer = try await approval(of: offer!) }
        } catch PCError.unauthorized { problem = .signedOut } catch PCError.noSpace { problem = .stopped(.noSpace) } catch { problem = .stopped(.unreachable) }
        guard !Task.isCancelled else { return } // stop() has seen to everything
        pendingOffer = nil
        offering = nil
        switch offer?.state {
        case _ where problem != nil: halt = problem
        case .accepted:
            offersMade += 1
            for (row, id) in ids.enumerated() {
                ledger.update(id) {
                    guard $0.state == .prepared || $0.state == .picked, $0.size == files[row].size else { return }
                    $0.state = .offered
                    $0.offerID = offer!.id
                    $0.row = row
                    $0.wireName = files[row].name
                    $0.attempts = 0
                }
            }
            try? ledger.save() // before the first upload: a relaunch has to know which offer to ask about
        case .denied, .canceled: halt = .stopped(.declined)
        default: isUnanswered = true
        }
        pump()
    }

    private func approval(of offer: Offer) async throws -> Offer {
        pcAsks = true
        pendingOffer = offer.id
        publish()
        var state = offer.state
        for _ in 0..<timing.approvalTries where state == .pending {
            try await Task.sleep(for: .seconds(timing.approvalPoll))
            do { state = try await link.offerState(id: offer.id) } catch PCError.unreachable {} catch PCError.notFound { state = .expired }
        }
        return Offer(id: offer.id, state: state)
    }

    // MARK: - uploads

    private func uploadMore() {
        while uploading.count < Self.parallel, let item = ledger.first(.toUpload) {
            ledger.update(item.id) { $0.state = .uploading }
            uploading[item.id] = Task { await upload(item.id) }
        }
    }

    private func upload(_ id: UUID) async {
        var offset: Int64 = 0
        var isProbe = false
        var answers = false // the PC is there: then a failure is about this file
        while let item = ledger[id], item.state == .uploading, let offer = item.offerID, let row = item.row, let name = item.wireName, let local = item.localFile {
            bytes[id] = offset
            let outcome = await send(prepared.appending(path: local), offer: offer, name: name, row: row, offset: offset, id: id)
            if outcome == .saved { return arrived(id) }
            if halt != nil || Task.isCancelled { return leave(id) }
            if outcome == .error(.http(500)) { answers = true }
            var action = isProbe ? UploadDecider.afterProbe(outcome, item: item) : UploadDecider.afterUpload(outcome, item: item)
            isProbe = false
            while case .askStatus(let after) = action {
                ledger.update(id) { $0.attempts += 1 }
                if after > 0 {
                    reconnecting.insert(id)
                    publish()
                    try? await Task.sleep(for: .seconds(after * timing.second))
                }
                if halt != nil || Task.isCancelled { return leave(id) }
                guard let now = ledger[id] else { return }
                do {
                    action = UploadDecider.afterStatus(try await link.uploadStatus(offer: offer, name: name), item: now)
                    answers = true
                } catch {
                    answers = false
                    action = UploadDecider.afterUpload(.error(error as? PCError ?? .unreachable), item: now)
                }
            }
            reconnecting.remove(id)
            if halt != nil || Task.isCancelled { return leave(id) }
            switch action {
            case .markSent: return arrived(id)
            case .resume(let received):
                if received > offset { ledger.update(id) { $0.attempts = 0 } } // it does get on
                offset = received
            case .restart:
                ledger.update(id) { $0.attempts += 1 }
                offset = 0
                isProbe = true
            case .leaveAmbiguous, .askStatus: return end(id) { $0.state = .ambiguous; $0.rounds += 1 }
            case .giveUp:
                halt = .stopped(.unreachable)
                return end(id) { $0.state = .ambiguous; if answers { $0.rounds += 1 } }
            case .fail(let error): return end(id) { $0.state = .failed; $0.problem = "\(error)" }
            case .canceledOnPC:
                deletePrepared(id)
                return end(id) { $0.state = .canceled }
            case .needsNewOffer:
                // The PC app was restarted: nothing of this offer is left there.
                for other in ledger.items where other.offerID == offer && (other.state == .offered || other.state == .ambiguous) { release(other.id) }
                ledger.update(id) { $0.rounds += 1 }
                release(id)
                return end(id) { _ in }
            case .signedOut:
                halt = .signedOut
                release(id)
                return end(id) { _ in }
            }
        }
        end(id) { _ in }
    }

    private func send(_ file: URL, offer: String, name: String, row: Int, offset: Int64, id: UUID) async -> UploadOutcome {
        var body = file
        do {
            if offset > 0 { body = try await Self.tail(of: file, from: offset) }
            defer { if offset > 0 { try? FileManager.default.removeItem(at: body) } }
            _ = try await link.upload(offer: offer, name: name, row: row, offset: offset, bodyFile: body) { [weak self] sent in
                Task { await self?.sent(offset + sent, of: id) }
            }
            return .saved
        } catch { return .error(error as? PCError ?? .unreachable) }
    }

    private func sent(_ count: Int64, of id: UUID) {
        if ledger[id]?.state == .uploading { bytes[id] = max(bytes[id] ?? 0, count) }
    }

    private func arrived(_ id: UUID) {
        remember(id)
        end(id) { $0.state = .sent; $0.problem = nil }
    }

    /// The send was halted while this upload was on its way.
    private func leave(_ id: UUID) { end(id) { if $0.state == .uploading { $0.state = .ambiguous } } }

    private func end(_ id: UUID, _ change: (inout SendItem) -> Void) {
        ledger.update(id, change)
        uploading[id] = nil
        reconnecting.remove(id)
        bytes[id] = nil
        pump()
    }

    /// Back among the prepared files, for another offer.
    private func release(_ id: UUID) {
        ledger.update(id) {
            $0.state = $0.rounds >= Self.maxRounds ? .failed : $0.stateOutsideOffers
            $0.offerID = nil
            $0.row = nil
            $0.wireName = nil
            $0.attempts = 0
        }
    }

    /// It is on the PC: its copy can go, and "not sent yet" leaves it out from now on.
    private func remember(_ id: UUID) {
        if let item = ledger[id] {
            if let key = item.key { record?.insert(key) }
            arrived(item)
        }
        deletePrepared(id)
    }

    private func deletePrepared(_ id: UUID) {
        guard let file = ledger[id]?.localFile else { return }
        try? FileManager.default.removeItem(at: prepared.appending(path: file))
        ledger.update(id) { $0.localFile = nil }
    }

    // MARK: - receipts

    /// An offer whose only open files are ones nobody knows about is ended, and the PC's answer tells. When nothing
    /// else goes on, files that do not fit on the phone are not waited for: they go into another offer.
    private func settleMore() {
        guard settling == nil, ledger.count(.ambiguous) > 0 else { return }
        var open: [String: Bool] = [:] // offer: only ambiguous files left
        for item in ledger.items where !item.state.isFinished { if let offer = item.offerID { open[offer] = (open[offer] ?? true) && item.state == .ambiguous } }
        guard let offer = open.first(where: \.value)?.key ?? (isStuck ? ledger.first(.ambiguous)?.offerID : nil) else { return }
        settling = Task {
            var problem: Halt?
            var saved: [Int] = []
            do { saved = try await link.cancelOffer(id: offer) } catch PCError.notFound {} catch PCError.unauthorized { problem = .signedOut } catch { problem = .stopped(.unreachable) }
            guard !Task.isCancelled else { return }
            settling = nil
            if let problem { halt = problem } else { settle(offer, saved: saved) }
            pump()
        }
    }

    private func settle(_ offer: String, saved: [Int]) {
        let rows = Set(saved)
        for item in ledger.items where item.offerID == offer && !item.state.isFinished {
            if let row = item.row, rows.contains(row) {
                remember(item.id)
                ledger.update(item.id) { $0.state = .sent; $0.problem = nil }
            } else { release(item.id) }
        }
    }

    // MARK: - progress

    public func snapshot() -> SendProgress {
        var p = SendProgress()
        p.sent = ledger.count(.sent)
        p.failed = ledger.count(.failed)
        p.needsReselect = ledger.count(.needsReselect)
        p.total = ledger.items.count - ledger.count(.canceled)
        p.prepared = p.sent + ledger.count(.onDisk)
        p.late = ledger.count(.late)
        p.canceled = ledger.count(.canceled)
        p.isPhoneFull = isFull && ledger.count(.onDisk) == 0 && preparing.isEmpty
        p.bytesSent = ledger.bytesSent + bytes.values.reduce(0, +)
        p.bytesTotal = ledger.unmeasured == 0 ? ledger.bytesTotal : nil
        switch halt {
        case .signedOut: p.phase = .signedOut
        case .stopped(let reason): p.phase = .stopped(reason)
        case nil:
            p.phase = if ledger.items.isEmpty { .idle } else if !hasWork { .finished } else if pendingOffer != nil { .waitingForApproval } else if !reconnecting.isEmpty { .reconnecting } else if !uploading.isEmpty || p.sent > 0 { .sending } else { .preparing }
        }
        return p
    }

    private func publish() { report.yield(snapshot()) }

    private func saveSoon() {
        guard saving == nil else { return }
        saving = Task {
            try? await Task.sleep(for: .seconds(timing.save))
            let write = ledger.saving()
            let started = Date()
            await Task.detached(priority: .utility) { try? write() }.value
            // thousands of files: do not spend the whole time writing
            try? await Task.sleep(for: .seconds(Date().timeIntervalSince(started) * 10))
            saving = nil
        }
    }

    // MARK: - helpers

    private static func tail(of file: URL, from offset: Int64) async throws -> URL {
        let out = file.appendingPathExtension("tail")
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        try input.seek(toOffset: UInt64(offset))
        try SendLedger.writeProtected(Data(), to: out)
        let output = try FileHandle(forWritingTo: out)
        defer { try? output.close() }
        while let part = try input.read(upToCount: 4 << 20), !part.isEmpty { try output.write(contentsOf: part) }
        return out
    }

    /// nil when it failed or took longer than `seconds`.
    private static func limited<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async throws -> T) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { try? await work() }
            group.addTask { try? await Task.sleep(for: .seconds(seconds)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}
