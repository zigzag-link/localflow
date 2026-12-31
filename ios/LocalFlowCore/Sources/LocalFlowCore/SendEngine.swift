import Foundation

public struct PreparedFile: Sendable {
    public let file: URL
    public let suggestedName: String?
    public init(file: URL, suggestedName: String?) { self.file = file; self.suggestedName = suggestedName }
}

/// Where the files come from: the photo picker, the file picker, the share sheet.
public protocol ItemSource: Sendable {
    /// Puts a copy of the item into `folder`, under a name no other item has.
    func prepare(_ id: UUID, into folder: URL) async throws -> PreparedFile
}

public enum StopReason: Sendable, Equatable { case byPerson, declined, noAnswer, noSpace, unreachable, relaunched }

public struct SendProgress: Sendable, Equatable {
    public enum Phase: Sendable, Equatable { case idle, preparing, waitingForApproval, sending, reconnecting, stopped(StopReason), finished, signedOut }
    public var phase = Phase.idle
    public var total = 0, prepared = 0, sent = 0, failed = 0, needsReselect = 0
    public var bytesSent: Int64 = 0
    /// Some items take long to load, usually because they come from iCloud.
    public var hasSlowItems = false

    public init() {}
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

    private enum Halt { case stopped(StopReason), signedOut }
    private var halt: Halt?
    private var sources: [UUID: any ItemSource] = [:]
    private var numbers: [UUID: Int] = [:]
    private var loading: Set<UUID> = [], slow: Set<UUID> = [], stuck: Set<UUID> = []
    private var preparing: [UUID: Task<Void, Never>] = [:]
    private var uploading: [UUID: Task<Void, Never>] = [:]
    private var reconnecting: Set<UUID> = []
    private var bytes: [UUID: Int64] = [:]
    private var offering: Task<Void, Never>?
    private var pendingOffer: String?
    private var settling: Task<Void, Never>?
    private var heartbeat: Task<Void, Never>?
    private var saving: Task<Void, Never>?
    private var pcAsks = false
    private var offersMade = 0
    private var startedAt = Date()
    private var firstPreparedAt: Date?
    private var preparedCount = 0

    /// `folder` holds the prepared copies and the record of the send.
    public init(link: any PCLink, folder: URL, planner: OfferPlanner = OfferPlanner(), timing: Timing = Timing(), freeSpace: @escaping @Sendable () -> Int64 = { .max }) throws {
        self.link = link
        self.planner = planner
        self.timing = timing
        self.freeSpace = freeSpace
        prepared = folder.appending(path: "prepared")
        try FileManager.default.createDirectory(at: prepared, withIntermediateDirectories: true)
        ledger = SendLedger(file: folder.appending(path: "ledger.json"), preparedFolder: prepared)
        (progress, report) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        if ledger.items.contains(where: { $0.state != .sent && $0.state != .canceled }) { halt = .stopped(.relaunched) }
    }

    // MARK: - what the app calls

    public func start(_ ids: [UUID], assetIDs: [String?], source: any ItemSource) {
        let batch = UUID()
        if !hasWork {
            ledger.remove { $0.state == .sent || $0.state == .canceled }
            offersMade = 0
            startedAt = Date()
            firstPreparedAt = nil
            preparedCount = 0
        }
        let chosenAgain = Set(assetIDs.compactMap { $0 })
        ledger.remove { item in item.state == .needsReselect && item.assetID.map(chosenAgain.contains) == true }
        sources[batch] = source
        for (i, id) in ids.enumerated() { numbers[id] = i }
        ledger.add(zip(ids, assetIDs).map { SendItem(id: $0, batch: batch, assetID: $1) })
        halt = nil
        pump()
    }

    /// Goes on with everything that has not arrived.
    public func resume() {
        halt = nil
        offersMade = 0
        pump()
    }

    public func retryFailed() {
        for item in ledger.items where item.state == .failed {
            ledger.update(item.id) {
                $0.state = item.localFile != nil ? .prepared : sources[item.batch] != nil ? .picked : .needsReselect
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
        for task in preparing.values { task.cancel() }
        for id in preparing.keys { ledger.update(id) { if $0.state == .preparing { $0.state = .picked } } }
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
        reconnecting = []
        publish()
        try? ledger.save()
    }

    public func items() -> [SendItem] { ledger.items }
    public func save() { try? ledger.save() }

    // MARK: - the pump: whatever can be done now is started, and every end comes back here

    private var hasWork: Bool { ledger.items.contains { !$0.state.isFinished } }

    private func pump() {
        if halt == nil {
            prepareMore()
            offerMore()
            uploadMore()
            settleMore()
        }
        publish()
        saveSoon()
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

    private func prepareMore() {
        while loading.count < Self.parallel, let item = ledger.items.first(where: { $0.state == .picked && sources[$0.batch] != nil }), let source = sources[item.batch] {
            guard freeSpace() >= Self.minimumFreeSpace else { return }
            let id = item.id, folder = prepared
            ledger.update(id) { $0.state = .preparing }
            loading.insert(id)
            preparing[id] = Task {
                do { finished(id, .success(try await source.prepare(id, into: folder))) } catch { finished(id, .failure(error)) }
            }
            Task {
                try? await Task.sleep(for: .seconds(timing.slowAfter))
                guard preparing[id] != nil else { return }
                if slow.count < Self.parallel, loading.remove(id) != nil { slow.insert(id) }
                pump()
                try? await Task.sleep(for: .seconds(max(0, timing.stuckAfter - timing.slowAfter)))
                guard preparing[id] != nil else { return }
                stuck.insert(id)
                pump()
            }
        }
    }

    private func finished(_ id: UUID, _ result: Result<PreparedFile, Error>) {
        preparing[id] = nil
        loading.remove(id)
        slow.remove(id)
        stuck.remove(id)
        guard let state = ledger[id]?.state, state == .preparing || state == .picked else { return pump() }
        switch result {
        case .success(let file):
            let size = (try? FileManager.default.attributesOfItem(atPath: file.file.path)[.size] as? NSNumber)?.int64Value
            ledger.update(id) {
                $0.state = size == nil ? .failed : .prepared
                $0.size = size
                $0.localFile = file.file.lastPathComponent
                $0.name = Names.fileName(suggested: file.suggestedName, loaded: file.file, index: numbers[id] ?? 0)
            }
            preparedCount += 1
            if firstPreparedAt == nil { firstPreparedAt = Date() }
        case .failure(let error):
            guard state == .preparing else { break } // stopped, and picked again later
            ledger.update(id) {
                $0.state = .failed
                $0.problem = "\((error as NSError).domain) \((error as NSError).code)"
            }
        }
        pump()
    }

    // MARK: - offers

    private func offerMore() {
        guard offering == nil else { return }
        let rate = preparedCount >= 5 ? Double(preparedCount) / max(Date().timeIntervalSince(startedAt), 0.001) : nil
        guard let next = planner.next(OfferPlanner.Situation(items: ledger.items, isWaitingForApproval: pendingOffer != nil, pcAsks: pcAsks, offersMade: offersMade,
                                                             firstPreparedAt: firstPreparedAt, preparedPerSecond: rate, stuck: stuck, now: Date())) else { return }
        let names = Names.uniqueInOffer(next.map { $0.name ?? "file" })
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
                    guard $0.state == .prepared else { return }
                    $0.state = .offered
                    $0.offerID = offer!.id
                    $0.row = row
                    $0.wireName = files[row].name
                    $0.attempts = 0
                }
            }
        case .denied, .canceled: halt = .stopped(.declined)
        default: halt = .stopped(.noAnswer)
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
        while uploading.count < Self.parallel, let item = ledger.items.first(where: { $0.state == .offered }) {
            ledger.update(item.id) { $0.state = .uploading }
            uploading[item.id] = Task { await upload(item.id) }
        }
    }

    private func upload(_ id: UUID) async {
        var offset: Int64 = 0
        var isProbe = false
        while let item = ledger[id], item.state == .uploading, let offer = item.offerID, let row = item.row, let name = item.wireName, let local = item.localFile {
            bytes[id] = offset
            let outcome = await send(prepared.appending(path: local), offer: offer, name: name, row: row, offset: offset, id: id)
            if outcome == .saved { return arrived(id) }
            if halt != nil || Task.isCancelled { return leave(id) }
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
                do { action = UploadDecider.afterStatus(try await link.uploadStatus(offer: offer, name: name), item: now) } catch {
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
            case .leaveAmbiguous, .askStatus: return end(id) { $0.state = .ambiguous }
            case .giveUp:
                halt = .stopped(.unreachable)
                return end(id) { $0.state = .ambiguous }
            case .fail(let error): return end(id) { $0.state = .failed; $0.problem = "\(error)" }
            case .canceledOnPC:
                deletePrepared(id)
                return end(id) { $0.state = .canceled }
            case .needsNewOffer:
                // The PC app was restarted: nothing of this offer is left there.
                for other in ledger.items where other.offerID == offer && (other.state == .offered || other.state == .ambiguous) { release(other.id) }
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
        deletePrepared(id)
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
            $0.rounds += 1
            $0.state = $0.rounds >= Self.maxRounds ? .failed : .prepared
            $0.offerID = nil
            $0.row = nil
            $0.wireName = nil
            $0.attempts = 0
        }
    }

    private func deletePrepared(_ id: UUID) {
        guard let file = ledger[id]?.localFile else { return }
        try? FileManager.default.removeItem(at: prepared.appending(path: file))
        ledger.update(id) { $0.localFile = nil }
    }

    // MARK: - receipts

    /// An offer whose only open files are ones nobody knows about is ended, and the PC's answer tells.
    private func settleMore() {
        guard settling == nil else { return }
        var open: [String: Bool] = [:] // offer: only ambiguous files left
        for item in ledger.items where !item.state.isFinished { if let offer = item.offerID { open[offer] = (open[offer] ?? true) && item.state == .ambiguous } }
        guard let offer = open.first(where: \.value)?.key else { return }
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
                deletePrepared(item.id)
                ledger.update(item.id) { $0.state = .sent; $0.problem = nil }
            } else { release(item.id) }
        }
    }

    // MARK: - progress

    public func snapshot() -> SendProgress {
        var p = SendProgress()
        for item in ledger.items {
            p.total += 1
            switch item.state {
            case .sent: p.sent += 1; p.bytesSent += item.size ?? 0
            case .failed: p.failed += 1
            case .needsReselect: p.needsReselect += 1
            case .canceled: p.total -= 1
            default: p.bytesSent += bytes[item.id] ?? 0
            }
            if item.size != nil { p.prepared += 1 }
        }
        p.hasSlowItems = !slow.isEmpty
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
            saving = nil
            try? ledger.save()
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
