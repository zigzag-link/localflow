import Foundation

/// A file that came from the computer.
public struct ReceivedItem: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public let name: String
    public let size: Int64
    public let time: Date
    public let target: SaveTarget
    public let fileName: String?
    public let detour: Saved.Detour?

    public init(name: String, size: Int64, time: Date = Date(), target: SaveTarget, fileName: String? = nil, detour: Saved.Detour? = nil) {
        id = UUID()
        self.name = name
        self.size = size
        self.time = time
        self.target = target
        self.fileName = fileName
        self.detour = detour
    }
}

/// What came from the computer, newest first, the files it does not know yet that they are saved, and the last ones
/// it does know: its app can die before it has written that down.
struct ReceivedStore: Sendable {
    static let limit = 500
    private struct Contents: Codable { var items: [ReceivedItem] = [], unconfirmed: [String] = []; var told: [String]? }
    private var contents: Contents
    private let file: URL

    var items: [ReceivedItem] { contents.items }
    var unconfirmed: [String] { contents.unconfirmed }
    var told: [String] { contents.told ?? [] }

    init(file: URL) {
        self.file = file
        contents = (try? JSONDecoder().decode(Contents.self, from: Data(contentsOf: file))) ?? Contents()
    }

    mutating func add(_ item: ReceivedItem, waitingFor id: String) {
        contents.items = Array(([item] + contents.items).prefix(Self.limit))
        contents.unconfirmed.append(id)
        save()
    }

    mutating func confirmed(_ id: String) {
        contents.unconfirmed.removeAll { $0 == id }
        contents.told = Array(([id] + told.filter { $0 != id }).prefix(Self.limit))
        save()
    }

    mutating func clear() {
        contents.items = []
        save()
    }

    private func save() { try? SendLedger.writeProtected(JSONEncoder().encode(contents), to: file) }
}
