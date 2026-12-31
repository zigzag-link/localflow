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
    private var watching: Task<Void, Never>?

    static let mostCompatibleKey = "mostCompatible"

    init(pairing: Pairing, token: String, signedOut: @escaping () -> Void) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpMaximumConnectionsPerHost = 6 // 4 uploads and the short requests
        configuration.waitsForConnectivity = false
        let client = PCClient(address: pairing.address, token: token, transport: URLSessionTransport(configuration: configuration))
        engine = try? SendEngine(link: client, folder: SharedPaths.container.appending(path: "send"), freeSpace: Self.freeSpace)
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

    func pickedPhotos(_ results: [PHPickerResult]) {
        guard !results.isEmpty, let engine else { return }
        let ids = results.map { _ in UUID() }
        let source = PhotoPickerLoader(Dictionary(uniqueKeysWithValues: zip(ids, results.map(\.itemProvider))))
        let assets = results.map(\.assetIdentifier)
        Task { await engine.start(ids, assetIDs: assets, source: source) }
    }

    func stop() { Task { await engine?.stop() } }
    func resume() { Task { await engine?.resume() } }
    func retry() { Task { await engine?.retryFailed() } }
    func save() { Task { await engine?.save() } }

    private func take(_ progress: SendProgress) async {
        guard let engine else { return }
        let items = await engine.items()
        failed = Array(items.lazy.filter { $0.state == .failed }.prefix(200))
        current = Array(items.lazy.filter { $0.state == .uploading }.prefix(8))
        toReselect = items.filter { $0.state == .needsReselect }.compactMap(\.assetID)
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
