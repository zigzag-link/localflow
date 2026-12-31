import LocalFlowCore
import PhotosUI
import SwiftUI

/// The last send that ended, for the empty Send screen.
struct LastSent: Codable, Equatable { var count: Int; var date: Date }

@MainActor @Observable final class SendModel {
    private(set) var progress = SendProgress()
    private(set) var failed: [SendItem] = []
    private(set) var current: [SendItem] = []
    private(set) var lastSent: LastSent?
    /// Photos that were not ready when the app was closed.
    private(set) var toReselect: [String] = []
    private let engine: SendEngine?
    /// What this computer already has.
    let record: SentRecord
    private var watching: Task<Void, Never>?

    static let mostCompatibleKey = "mostCompatible"

    init(pairing: Pairing, token: String, signedOut: @escaping () -> Void) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpMaximumConnectionsPerHost = 6 // 4 uploads and the short requests
        configuration.waitsForConnectivity = false
        let client = PCClient(address: pairing.address, token: token, transport: URLSessionTransport(configuration: configuration))
        let folder = SharedPaths.container.appending(path: "send")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        record = SentRecord(file: folder.appending(path: "sent-\(pairing.pcID).txt"))
        engine = try? SendEngine(link: client, folder: folder, library: PhotoLibrary(), record: record, freeSpace: Self.freeSpace)
        lastSent = UserDefaults.standard.data(forKey: "lastSent").flatMap { try? JSONDecoder().decode(LastSent.self, from: $0) }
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

    var isActive: Bool {
        switch progress.phase {
        case .preparing, .waitingForApproval, .sending, .reconnecting: true
        default: false
        }
    }

    func send(_ items: [SendItem]) {
        guard !items.isEmpty, let engine else { return }
        Task { await engine.start(items, source: nil) }
    }

    /// The picker only names the photos when the library may be read; else it hands them over itself.
    func pickedPhotos(_ results: [PHPickerResult]) {
        guard !results.isEmpty, let engine else { return }
        let names = results.compactMap(\.assetIdentifier)
        if PhotoLibrary.hasAccess(), names.count == results.count {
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

    private func take(_ progress: SendProgress) async {
        guard let engine else { return }
        let rows = await engine.rows()
        failed = rows.failed
        current = rows.uploading
        toReselect = progress.needsReselect == 0 ? [] : await engine.items().filter { $0.state == .needsReselect }.compactMap(\.assetID)
        if progress.phase == .finished, self.progress.phase != .finished, progress.sent > 0, self.progress.phase != .idle {
            lastSent = LastSent(count: progress.sent, date: Date())
            UserDefaults.standard.set(try? JSONEncoder().encode(lastSent), forKey: "lastSent")
        }
        self.progress = progress
        UIApplication.shared.isIdleTimerDisabled = isActive
    }

    private nonisolated static func freeSpace() -> Int64 {
        let values = try? SharedPaths.container.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? .max
    }
}
