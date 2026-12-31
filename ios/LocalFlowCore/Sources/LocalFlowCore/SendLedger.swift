import Foundation

public enum FileState: String, Codable, Sendable {
    case picked
    /// The app was closed before this item was prepared; the picker's hold on it is gone.
    case needsReselect
    case preparing, prepared
    /// In an offer the PC accepted.
    case offered
    case uploading
    /// Sent, but the answer got lost. The PC's receipt decides.
    case ambiguous
    case sent, failed, canceled

    public var isFinished: Bool { self == .sent || self == .canceled || self == .failed || self == .needsReselect }
}

public struct SendItem: Codable, Identifiable, Sendable, Equatable {
    public let id: UUID
    public let batch: UUID
    /// The photo's identifier, to choose it again after a relaunch.
    public var assetID: String?
    public var name: String?
    public var wireName: String?
    public var size: Int64?
    /// Inside the folder for prepared files.
    public var localFile: String?
    public var offerID: String?
    public var row: Int?
    public var state = FileState.picked
    public var attempts = 0
    /// Offers this item was in without arriving.
    public var rounds = 0
    public var problem: String?

    public init(id: UUID = UUID(), batch: UUID, assetID: String? = nil) {
        self.id = id
        self.batch = batch
        self.assetID = assetID
    }
}

/// Every file of a send, kept on disk so that nothing is sent twice after a relaunch.
/// Not thread-safe: it belongs to the send engine.
public final class SendLedger {
    public private(set) var items: [SendItem] = []
    private var position: [UUID: Int] = [:]
    private let file: URL
    private let write: (Data, URL) throws -> Void

    public init(file: URL, preparedFolder: URL, write: @escaping (Data, URL) throws -> Void = SendLedger.writeProtected) {
        self.file = file
        self.write = write
        guard let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([SendItem].self, from: data) else { return }
        items = saved.map { item in
            var item = item
            let isPrepared = item.localFile.map { FileManager.default.fileExists(atPath: preparedFolder.appending(path: $0).path) } ?? false
            switch item.state {
            case .offered, .uploading, .ambiguous: item.state = .ambiguous
            case .picked, .preparing: item.state = .needsReselect
            case .prepared where !isPrepared: item.state = .needsReselect
            default: break
            }
            return item
        }
        index()
    }

    public func add(_ new: [SendItem]) {
        items += new
        index()
    }

    public func update(_ id: UUID, _ change: (inout SendItem) -> Void) {
        guard let i = position[id] else { return }
        change(&items[i])
    }

    public subscript(id: UUID) -> SendItem? { position[id].map { items[$0] } }

    public func remove(where isGone: (SendItem) -> Bool) {
        items.removeAll(where: isGone)
        index()
    }

    public func save() throws { try write(JSONEncoder().encode(items), file) }

    private func index() { position = Dictionary(uniqueKeysWithValues: items.enumerated().map { ($1.id, $0) }) }

    public static func writeProtected(_ data: Data, to file: URL) throws {
        #if os(iOS)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: file, options: .atomic)
        #endif
    }
}
