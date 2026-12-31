import Foundation

/// One send that is over.
public struct PastSend: Codable, Sendable, Equatable, Identifiable {
    public enum Outcome: String, Codable, Sendable { case done, canceled }
    public let id: UUID
    public var date: Date
    public var pcName: String
    public var sent: Int
    /// Everything that was chosen and did not arrive, for whatever reason.
    public var failed: Int
    public var bytes: Int64
    public var outcome: Outcome

    public init(id: UUID, date: Date, pcName: String, sent: Int, failed: Int, bytes: Int64, outcome: Outcome) {
        self.id = id
        self.date = date
        self.pcName = pcName
        self.sent = sent
        self.failed = failed
        self.bytes = bytes
        self.outcome = outcome
    }

    public init(id: UUID, date: Date = Date(), pcName: String, _ progress: SendProgress, _ outcome: Outcome) {
        self.init(id: id, date: date, pcName: pcName, sent: progress.sent, failed: progress.missing, bytes: progress.bytesSent, outcome: outcome)
    }
}

/// The sends that are over, newest first.
public struct SendHistory: Sendable {
    public static let limit = 100
    public private(set) var sends: [PastSend]
    private let file: URL

    public init(file: URL) {
        self.file = file
        sends = (try? JSONDecoder().decode([PastSend].self, from: Data(contentsOf: file))) ?? []
    }

    /// Files tried again belong to the same send, so it replaces its earlier entry. Its date is that of the last file that arrived.
    public mutating func put(_ send: PastSend) {
        var send = send
        if let old = sends.first(where: { $0.id == send.id }), old.sent == send.sent { send.date = old.date }
        sends.removeAll { $0.id == send.id }
        sends = Array(([send] + sends).prefix(Self.limit))
        save()
    }

    public mutating func clear() {
        sends = []
        save()
    }

    private func save() { try? SendLedger.writeProtected(JSONEncoder().encode(sends), to: file) }
}
