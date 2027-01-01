import LocalFlowCore
import SwiftUI

@MainActor @Observable final class ReceiveModel {
    private(set) var state = ReceiveState()
    /// Files that came while the page was not open.
    private(set) var unseen = 0
    /// Counts up when everything that was on its way is here.
    private(set) var batches = 0
    /// Files of the batch on its way that are here.
    private var arrived = 0
    /// Files can be moved or deleted in the Files app at any time. Counts up to have the page look again.
    private(set) var looks = 0
    var isShown = false { didSet { if isShown { unseen = 0 } } }
    let player = AudioPlayer()
    private let receiver: Receiver
    private var work: [Task<Void, Never>] = []
    private var isStarted = false

    init(place: PCPlace, token: String, pcID: String) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        receiver = Receiver(link: PCClient(place: place, token: token, transport: URLSessionTransport(configuration: configuration)), saver: PhotoSaver(),
                            folder: SharedPaths.container.appending(path: "receive/\(pcID)"), freeSpace: SendModel.freeSpace)
        work = [
            // iOS stops this with the app. Back in front it goes on, and a file that was cut goes on where it stopped.
            Task { [receiver] in
                while !Task.isCancelled {
                    await receiver.pollOnce()
                    try? await Task.sleep(for: .seconds(3))
                }
            },
            Task { [weak self, receiver] in
                for await _ in receiver.changes {
                    let new = await receiver.state
                    guard let self else { return }
                    take(new)
                    try? await Task.sleep(for: .milliseconds(150)) // the stream keeps only the newest
                }
            },
        ]
    }

    private func take(_ new: ReceiveState) {
        let known = state.items.first?.id
        let came = isStarted ? new.items.prefix { $0.id != known }.count : 0
        isStarted = true
        if !isShown { unseen = new.items.isEmpty ? 0 : unseen + came }
        arrived += came
        if !new.isActive {
            if arrived > 0, new.failed.isEmpty { batches += 1 }
            arrived = 0
        }
        state = new
        Awake.keep(new.isActive, for: "receive")
    }

    func look() { looks += 1 }
    func retry() { Task { await receiver.retryFailed() } }
    func clearHistory() { Task { await receiver.clearHistory() } }

    /// nil when the person moved or deleted it in the Files app.
    func url(of item: ReceivedItem) -> URL? {
        guard let name = item.fileName else { return nil }
        let file = URL.documentsDirectory.appending(path: name)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    func play(_ item: ReceivedItem) {
        if player.playing?.id == item.id { player.toggle() } else if let file = url(of: item) { player.play(file, id: item.id, name: item.name) } else { look() }
    }

    /// This computer is let go of.
    func leave() {
        for task in work { task.cancel() }
        player.stop()
        Awake.keep(false, for: "receive")
        Task { [receiver] in await receiver.leave() }
    }
}
