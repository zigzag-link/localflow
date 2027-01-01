import LocalFlowCore
import PhotosUI
import SwiftUI

@MainActor @Observable final class SendModel {
    private(set) var progress = SendProgress()
    private(set) var failed: [SendItem] = []
    private(set) var current: [Upload] = []
    private(set) var history: SendHistory
    private(set) var speed: Double?
    private(set) var secondsLeft: Double?
    /// Photos that were not ready when the app was closed.
    private(set) var toReselect: [String] = []
    private(set) var photos = PhotoCounts.notAsked
    /// What the look at the library is for. Nothing is counted before the person chose.
    private var choice: PhotoChoice?
    private var look: Task<Void, Never>?
    private var looks = 0
    private let kept = PhotoFiles()
    private(set) var isOnline: Bool?
    private var rate = SendRate()
    private let pcName: String
    private let client: PCClient
    private let place: PCPlace
    private var back = ComeBack()
    /// Since when a send has been waiting for the computer to come back.
    private var waitsSince: Date?
    private let engine: SendEngine?
    /// What this computer already has.
    let record: SentRecord
    private var watching: Task<Void, Never>?
    private let signedOut: () -> Void
    private let findComputer: () async -> Void
    private let shop: Shop
    private let picked: PickedFiles
    private let inbox = SharedInbox(folder: SharedPaths.inbox)
    /// Files that were shared with LocalFlow, but are more than what is still free: the person decides.
    private(set) var shared: [SendItem] = []
    private var takesShared = false
    /// More was shared while this send was open. It goes when the send is over.
    private(set) var sharedWaits = false
    private var isClosing = false
    /// Sends on their way to the engine, which may have to ask the library first.
    private var starting = 0
    /// The names and sizes of what was chosen are being read: a large folder takes a moment.
    private(set) var isListing = false
    /// There was no file in the chosen folders.
    private(set) var foundNothing = false
    /// Larger than what is still free: the person decides.
    var waiting: WaitingSend? { didSet { if waiting == nil, sharedWaits { Task { await takeShared() } } } }
    /// Ticked by hand, but more than the free ones: nothing else would tell that they are not on the computer.
    private(set) var leftOut = UserDefaults.standard.integer(forKey: "leftOut") { didSet { UserDefaults.standard.set(leftOut, forKey: "leftOut") } }

    static let mostCompatibleKey = "mostCompatible"
    /// Photos go into a folder for each month.
    static let byMonthKey = "byMonth"

    init(pairing: Pairing, place: PCPlace, token: String, shop: Shop, findComputer: @escaping () async -> Void, signedOut: @escaping () -> Void) {
        self.shop = shop
        self.findComputer = findComputer
        self.signedOut = signedOut
        pcName = pairing.pcName
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpMaximumConnectionsPerHost = 6 // 4 uploads and the short requests
        configuration.waitsForConnectivity = false
        self.place = place
        client = PCClient(place: place, token: token, transport: URLSessionTransport(configuration: configuration))
        let folder = SharedPaths.container.appending(path: "send")
        let own = Self.folder(for: pairing.pcID, in: folder)
        record = SentRecord(file: folder.appending(path: "sent-\(pairing.pcID).txt"))
        picked = PickedFiles(file: own.appending(path: "picked.json"))
        engine = try? SendEngine(link: client, folder: own, library: PhoneFiles(picked: picked), record: record, arrived: { [free = shop.free, inbox] in free.arrived($0); inbox.remove($0) }, freeSpace: Self.freeSpace)
        history = SendHistory(file: folder.appending(path: "history.json"))
        guard let engine else { return }
        watching = Task { [weak self] in
            await self?.take(engine.snapshot())
            for await progress in engine.progress {
                guard let self else { return }
                await take(progress)
                if progress.phase == .signedOut { signedOut() }
                try? await Task.sleep(for: .milliseconds(150)) // the stream keeps only the newest
            }
        }
    }

    /// A send belongs to one computer: "all files are on the computer" must never be said of another one. What a
    /// send to another computer left behind is deleted; what arrived there stays in its record.
    nonisolated static func folder(for pcID: String, in folder: URL) -> URL {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name != pcID && name != "history.json" && !name.hasPrefix("sent-") {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
        let own = folder.appending(path: pcID)
        try? FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        return own
    }

    func send(_ items: [SendItem]) {
        mayPay(for: items) { [weak self] in self?.start($0) }
    }

    /// Goes on with all of them, or first asks: pay, or send only the part that is free.
    private func mayPay(for items: [SendItem], _ go: @escaping ([SendItem]) -> Void) {
        let photos = shop.free.count(items)
        guard !shop.isPaid, photos > shop.free.left else { return go(items) }
        waiting = WaitingSend(photos: photos, others: shop.free.others(items), sendAll: { go(items) }, sendFree: { [free = shop.free] in go(free.part(of: items)) })
    }

    private func start(_ items: [SendItem]) {
        guard !items.isEmpty, let engine else { return }
        begin()
        launch { await engine.start(Self.inFolders(items), source: nil) }
    }

    private func launch(_ work: @escaping @MainActor () async -> Void) {
        starting += 1
        Task { await work(); starting -= 1 }
    }

    /// The photos come with the folder of their month, whether it is wanted or not. A file keeps its own folder.
    private static func inFolders(_ items: [SendItem]) -> [SendItem] {
        if UserDefaults.standard.bool(forKey: byMonthKey) { return items }
        return items.map { var item = $0; if item.pick == nil { item.folder = nil }; return item }
    }

    /// Files and folders of the Files app.
    func pickedFiles(_ places: [URL]) {
        guard !places.isEmpty, !isListing else { return }
        isListing = true
        foundNothing = false
        Task {
            let items = await Self.list(places, in: picked)
            isListing = false
            if !items.isEmpty { return sendFiles(items) }
            foundNothing = true
            if sharedWaits { await takeShared() }
        }
    }

    private func sendFiles(_ items: [SendItem]) {
        mayPay(for: items) { [weak self] part in
            guard let self else { return }
            shared = []
            start(part)
            leftOut = items.count - part.count
        }
    }

    @concurrent nonisolated private static func list(_ places: [URL], in picked: PickedFiles) async -> [SendItem] { picked.add(places) }

    @concurrent nonisolated private static func list(_ inbox: SharedInbox, in picked: PickedFiles) async -> [SendItem] {
        let entries = inbox.entries()
        return zip(entries, picked.each(entries.map(\.file))).flatMap { entry, items in
            if items.isEmpty { inbox.discard(entry.id) } // an empty folder
            return items.map { var item = $0; item.shared = entry.id; return item }
        }
    }

    /// Sends what other apps shared with LocalFlow, once nothing else is being sent. To share it was to ask for it, so
    /// it is only asked again when it is more than what is free. The page of a send that is complete gives way: it would
    /// look as if these had arrived too.
    func takeShared() async {
        guard let engine, !takesShared, !isClosing else { return }
        takesShared = true
        defer { takesShared = false }
        let old = await engine.items(), own = Set(old.compactMap(\.shared))
        let isMore = inbox.entries().contains { !own.contains($0.id) }
        if waiting != nil || isListing || starting > 0 { return sharedWaits = isMore } // it comes back here after that
        if isMore, leftOut == 0, await engine.snapshot().isComplete {
            for _ in 0..<40 where progress.phase != .finished { try? await Task.sleep(for: .milliseconds(50)) } // its line in the history comes first
            guard progress.phase == .finished, !isClosing else { return }
            await engine.clear()
            forget(old)
            await take(engine.snapshot()) // so that Done does not stay for the next send
            lookAgain() // the last look was before that send
        }
        let isIdle = await engine.snapshot().phase == .idle
        sharedWaits = isMore && !isIdle
        guard isIdle, !isListing, starting == 0 else { return }
        picked.forget(shared)
        shared = []
        guard isMore else { return }
        isListing = true
        let items = await Self.list(inbox, in: picked)
        isListing = false
        sharedWaits = await engine.snapshot().phase != .idle || starting > 0
        guard !items.isEmpty, !sharedWaits, shop.isPaid || shop.free.count(items) <= shop.free.left else { return shared = items }
        begin(isNew: true)
        await engine.start(items, source: nil)
        await take(engine.snapshot()) // a small file can be there before the next look, and would be missing in the history
    }

    func sendShared() { sendFiles(shared) }

    func deleteShared() {
        for id in Set(shared.compactMap(\.shared)) { inbox.discard(id) }
        picked.forget(shared)
        shared = []
    }

    /// Names the send that starts now. The name outlives the app, so that a send tried again after a relaunch
    /// stays one line in the history.
    private func begin(isNew: Bool? = nil) {
        look?.cancel()
        foundNothing = false
        if isNew ?? (progress.phase == .idle) { // `progress` lags a little behind
            UserDefaults.standard.set(UUID().uuidString, forKey: "sendID")
            leftOut = 0
        }
    }

    private func remember(_ p: SendProgress, _ outcome: PastSend.Outcome) {
        let id = UserDefaults.standard.string(forKey: "sendID").flatMap(UUID.init) ?? UUID()
        history.put(PastSend(id: id, pcName: pcName, p, outcome))
    }

    func clearHistory() { history.clear() }

    /// The picker only names the photos when the library may be read; else it hands them over itself.
    /// It also has to do that for the most compatible format, which only the picker can make.
    func pickedPhotos(_ results: [PHPickerResult]) {
        let items = results.map { SendItem(batch: UUID(), assetID: $0.assetIdentifier) }
        mayPay(for: items) { [weak self] part in
            guard let self else { return }
            let ids = Set(part.map(\.id)), isNew = progress.phase == .idle // else they still count as "not ready"
            start(zip(items, results).filter { ids.contains($0.0.id) }.map(\.1))
            if isNew { leftOut = items.count - part.count }
        }
    }

    private func start(_ results: [PHPickerResult]) {
        guard !results.isEmpty, let engine else { return }
        begin()
        choice = nil
        let names = results.compactMap(\.assetIdentifier)
        if PhotoLibrary.hasAccess(), !UserDefaults.standard.bool(forKey: Self.mostCompatibleKey), names.count == results.count {
            launch { [self] in
                let files = await PhotoLibrary.files(ofPhotos: names)
                if !files.isEmpty { await engine.start(Self.inFolders(files), source: nil) }
                let seen = Set(files.compactMap(\.assetID))
                let rest = results.filter { $0.assetIdentifier.map(seen.contains) != true } // not open to us, or without a file we know
                if !rest.isEmpty { await sendFromPicker(rest, to: engine) }
            }
        } else { launch { [self] in await sendFromPicker(results, to: engine) } }
    }

    private func sendFromPicker(_ results: [PHPickerResult], to engine: SendEngine) async {
        let ids = results.map { _ in UUID() }
        let source = PhotoPickerLoader(Dictionary(uniqueKeysWithValues: zip(ids, results.map(\.itemProvider))))
        let months = PhotoLibrary.hasAccess() ? await PhotoLibrary.months(ofPhotos: results.compactMap(\.assetIdentifier)) : [:]
        let items = zip(ids, results).map { id, result in
            var item = SendItem(id: id, batch: UUID(), assetID: result.assetIdentifier)
            item.folder = result.assetIdentifier.flatMap { months[$0] }
            return item
        }
        await engine.start(Self.inFolders(items), source: source)
    }

    func stop() { Task { await engine?.stop() } }
    func resume() { Task { await engine?.resume() } }
    func retry() { Task { await engine?.retryFailed() } }
    func save() { Task { await engine?.save() } }

    /// This computer is let go of. Nothing looks at this model any more, so it cleans up by itself. The rest of the send
    /// stays, with its files: it goes on when the same computer is connected again.
    func leave() {
        Task {
            await engine?.stop()
            if let end = await engine?.snapshot(), end.hasRest { remember(end, .canceled) }
            Awake.keep(false, for: "send")
        }
    }

    /// Asks once. After a refusal only the Settings app can change it.
    func mayReadPhotos() async -> Bool {
        if !PhotoLibrary.hasAccess(), !PhotoLibrary.wasRefused() { _ = await PhotoLibrary.askForAccess() }
        lookAgain()
        return PhotoLibrary.hasAccess()
    }

    /// Counts the chosen photos, and which of them the computer does not have yet. nil: back to the choices.
    func choose(_ new: PhotoChoice?) {
        choice = new
        foundNothing = false
        lookAgain()
    }

    /// People delete by what the last look said, so an old one is not shown.
    func lookAgain() {
        look?.cancel()
        looks += 1
        guard PhotoLibrary.hasAccess() else {
            choice = nil
            photos = PhotoLibrary.wasRefused() ? .refused : .notAsked
            return
        }
        guard let choice else {
            photos = .ready(isLimited: PhotoLibrary.isLimited())
            return
        }
        photos = .looking(0)
        look = Task { [record, kept, number = looks] in
            let scan = await PhotoLibrary.scan(choice, record: record, kept: kept) { n in
                Task { @MainActor [weak self] in if let self, looks == number, case .looking = photos { photos = .looking(n) } }
            }
            guard !Task.isCancelled else { return }
            if let scan { photos = .known(scan) } else { choose(nil) }
        }
    }

    /// Runs while the app is in front. It also makes this phone show as connected on the computer.
    func watchTheComputer() async {
        var missed = 0, pause: TimeInterval = 30, searchAt = Date.now
        while !Task.isCancelled {
            let asked = place.address
            var isThere = true, isKnown = true
            do { _ = try await client.me() } catch PCError.unauthorized { isKnown = false } catch { isThere = false }
            if Task.isCancelled { return }
            if place.address != asked { continue } // the answer of the old address
            if !isKnown { return signedOut() }
            isOnline = isThere
            if back.goesOn(isOnline: isThere, progress) { Task { await engine?.comeBack() } }
            keepAwake()
            if isThere { missed = 0; pause = 30 } else { missed += 1 }
            if missed > 1, Date.now >= searchAt { // less and less often: the computer may just be off
                searchAt = .now + pause
                pause = min(pause * 2, 300)
                Task { await findComputer() }
            }
            try? await Task.sleep(for: .seconds(4))
        }
    }

    /// The same computer has another address now. A send that lost it goes on there.
    func move(to address: PCAddress) {
        place.address = address
        isOnline = nil
    }

    var goesOnByItself: Bool { back.isDue(progress) }

    /// A locked phone cannot see that the computer is back. After half an hour the battery matters more.
    private func keepAwake() {
        if !goesOnByItself { waitsSince = nil } else if waitsSince == nil { waitsSince = .now }
        Awake.keep(progress.isActive || waitsSince.map { Date.now.timeIntervalSince($0) < 1800 } == true, for: "send")
    }

    /// Back to the start after a send.
    func close() {
        if !isClosing, progress.phase != .finished, progress.total > 0 { remember(progress, .done) } // stopped, with nothing left to send
        finish { await $0.clear() }
    }

    /// Once at a time: a second tap would hit the send of the shared files, which starts right after.
    private func finish(_ clear: @escaping @MainActor (SendEngine) async -> Void) {
        guard let engine, !isClosing else { return }
        isClosing = true
        photos = .looking(0) // the last look was before this send
        Task {
            let items = await engine.items()
            await clear(engine)
            forget(items)
            isClosing = false
            lookAgain()
            await takeShared() // more may have come in the meantime
        }
    }

    /// Nothing goes on with these any more.
    private func forget(_ items: [SendItem]) {
        for item in items { inbox.remove(item) }
        picked.clear()
    }

    /// Gives up the rest of a stopped send. What did not arrive counts as not sent, and can be sent another time.
    func cancelSend() {
        finish { [weak self] in
            let end = await $0.cancelRest()
            if end.total > 0 { self?.remember(end, .canceled) }
        }
    }

    private func take(_ progress: SendProgress) async {
        guard let engine else { return }
        let rows = await engine.rows()
        failed = rows.failed
        current = rows.uploading
        toReselect = progress.needsReselect == 0 ? [] : await engine.items().filter { $0.state == .needsReselect }.compactMap(\.assetID)
        if progress.phase == .finished, self.progress.phase != .finished, self.progress.phase != .idle {
            remember(progress, .done)
        }
        if progress.phase == .sending { rate.add(progress.bytesSent) } else { rate.reset() }
        speed = rate.bytesPerSecond
        let lost = failed.reduce(0) { $0 + ($1.size ?? 0) } // these do not come any more
        secondsLeft = progress.bytesTotal.flatMap { rate.secondsLeft(of: $0 - lost) }
        self.progress = progress
        keepAwake()
        if sharedWaits, progress.phase == .finished { Task { await takeShared() } }
    }

    nonisolated static func freeSpace() -> Int64 {
        let values = try? SharedPaths.container.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? .max
    }
}

extension SendProgress {
    var isActive: Bool {
        switch phase {
        case .preparing, .waitingForApproval, .sending, .reconnecting: true
        default: false
        }
    }

    /// From 0 to 1: by size once every size is known, else by the number of files.
    var fraction: Double {
        let files = Double(max(total, 1))
        guard let bytesTotal, bytesTotal > 0 else { return Double(sent) / files }
        // files that will not arrive may have no size, and must not look sent
        return min(Double(min(bytesSent, bytesTotal)) / Double(bytesTotal), Double(total - needsReselect - failed) / files)
    }

    /// `fraction` in whole hundredths, as long as files are missing. Never 100 percent: the last word is the computer's.
    var percent: Double? {
        guard phase != .idle, phase != .finished, phase != .signedOut, total == 0 || sent < total else { return nil }
        return min((fraction * 100).rounded(.down) / 100, 0.99)
    }
}
