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
    private(set) var isOnline: Bool?
    private var rate = SendRate()
    private let pcName: String
    private let client: PCClient
    private let engine: SendEngine?
    /// What this computer already has.
    let record: SentRecord
    private var watching: Task<Void, Never>?
    private let signedOut: () -> Void

    static let mostCompatibleKey = "mostCompatible"

    init(pairing: Pairing, token: String, signedOut: @escaping () -> Void) {
        self.signedOut = signedOut
        pcName = pairing.pcName
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpMaximumConnectionsPerHost = 6 // 4 uploads and the short requests
        configuration.waitsForConnectivity = false
        client = PCClient(address: pairing.address, token: token, transport: URLSessionTransport(configuration: configuration))
        let folder = SharedPaths.container.appending(path: "send")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        record = SentRecord(file: folder.appending(path: "sent-\(pairing.pcID).txt"))
        engine = try? SendEngine(link: client, folder: folder, library: PhotoLibrary(), record: record, freeSpace: Self.freeSpace)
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

    func send(_ items: [SendItem]) {
        guard !items.isEmpty, let engine else { return }
        begin()
        Task { await engine.start(items, source: nil) }
    }

    /// Names the send that starts now. The name outlives the app, so that a send tried again after a relaunch
    /// stays one line in the history.
    private func begin() {
        if progress.phase == .idle { UserDefaults.standard.set(UUID().uuidString, forKey: "sendID") }
    }

    private func remember(_ p: SendProgress, _ outcome: PastSend.Outcome) {
        let id = UserDefaults.standard.string(forKey: "sendID").flatMap(UUID.init) ?? UUID()
        history.put(PastSend(id: id, date: Date(), pcName: pcName, sent: p.sent, failed: p.failed, bytes: p.bytesSent, outcome: outcome))
    }

    func clearHistory() { history.clear() }

    /// The picker only names the photos when the library may be read; else it hands them over itself.
    /// It also has to do that for the most compatible format, which only the picker can make.
    func pickedPhotos(_ results: [PHPickerResult]) {
        guard !results.isEmpty, let engine else { return }
        begin()
        let names = results.compactMap(\.assetIdentifier)
        if PhotoLibrary.hasAccess(), !UserDefaults.standard.bool(forKey: Self.mostCompatibleKey), names.count == results.count {
            Task {
                let scan = await PhotoLibrary.scan(ids: names, record: record) { _ in }
                if scan.photos == results.count { return await engine.start(scan.all, source: nil) }
                await sendFromPicker(results, to: engine) // some of them are not open to us
            }
        } else { Task { await sendFromPicker(results, to: engine) } }
    }

    private func sendFromPicker(_ results: [PHPickerResult], to engine: SendEngine) async {
        let ids = results.map { _ in UUID() }
        let source = PhotoPickerLoader(Dictionary(uniqueKeysWithValues: zip(ids, results.map(\.itemProvider))))
        await engine.start(zip(ids, results).map { SendItem(id: $0, batch: UUID(), assetID: $1.assetIdentifier) }, source: source)
    }

    func stop() { Task { await engine?.stop() } }
    func resume() { Task { await engine?.resume() } }
    func retry() { Task { await engine?.retryFailed() } }
    func save() { Task { await engine?.save() } }

    /// Counts what is on the phone and what of it the computer does not have yet.
    func lookAtPhotos(asks: Bool) async {
        if asks { _ = await PhotoLibrary.askForAccess() }
        guard PhotoLibrary.hasAccess() else {
            photos = PhotoLibrary.wasRefused() ? .refused : .notAsked
            return
        }
        if case .known = photos {} else { photos = .looking(0) }
        let scan = await PhotoLibrary.scan(record: record) { n in Task { @MainActor [weak self] in if case .looking = self?.photos { self?.photos = .looking(n) } } }
        if !Task.isCancelled { photos = .known(scan) }
    }

    /// Runs while the app is in front. It also makes this phone show as connected on the computer.
    func watchTheComputer() async {
        while !Task.isCancelled {
            do { _ = try await client.me(); isOnline = true } catch PCError.unauthorized { signedOut() } catch { if !Task.isCancelled { isOnline = false } }
            try? await Task.sleep(for: .seconds(4))
        }
    }

    /// Back to the start after a send.
    func close() {
        if progress.phase != .finished, progress.total > 0 { remember(progress, .done) } // stopped, with nothing left to send
        Task { await engine?.clear(); await lookAtPhotos(asks: false) }
    }

    /// Gives up the rest of a stopped send. What did not arrive counts as not sent, and can be sent another time.
    func cancelSend() {
        Task {
            guard let end = await engine?.cancelRest() else { return }
            if end.total > 0 { remember(end, .canceled) }
            await lookAtPhotos(asks: false)
        }
    }

    private func take(_ progress: SendProgress) async {
        guard let engine else { return }
        let rows = await engine.rows()
        failed = rows.failed
        current = rows.uploading
        toReselect = progress.needsReselect == 0 ? [] : await engine.items().filter { $0.state == .needsReselect }.compactMap(\.assetID)
        if progress.phase == .finished, self.progress.phase != .finished, progress.sent > 0, self.progress.phase != .idle {
            remember(progress, .done)
        }
        if progress.phase == .sending { rate.add(progress.bytesSent) } else { rate.reset() }
        speed = rate.bytesPerSecond
        secondsLeft = progress.bytesTotal.flatMap { rate.secondsLeft(of: $0) }
        self.progress = progress
        UIApplication.shared.isIdleTimerDisabled = progress.isActive
    }

    private nonisolated static func freeSpace() -> Int64 {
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

    /// Something did not arrive yet and could still be sent.
    var hasRest: Bool { sent + failed + needsReselect < total }

    /// From 0 to 1: by size once every size is known, else by the number of files.
    var fraction: Double {
        if let bytesTotal, bytesTotal > 0 { return Double(min(bytesSent, bytesTotal)) / Double(bytesTotal) }
        return Double(sent) / Double(max(total, 1))
    }
}
