import Foundation

/// GET /api/hello. `caps` is only sent by PC versions newer than 1.5.1.
public struct Hello: Codable, Sendable, Equatable {
    public let app, id, name, version: String
    public let caps: [String]?
}

public enum PairStatus: Equatable, Sendable {
    case pending, denied, expired
    case approved(token: String, deviceID: String, pcName: String, pcID: String)
}

public enum PCError: Error, Equatable, Sendable {
    /// No answer at this address.
    case unreachable
    /// 401: this phone was removed on the PC.
    case unauthorized
    case wrongCode, tooManyAttempts, noSpace
    /// 403 on an upload.
    case offerNotAccepted
    /// 400 on an upload: no unfinished file of this name and size in the offer.
    case mismatch(canceled: Bool)
    /// 409 on an upload.
    case offsetMismatch(received: Int64)
    case notFound
    /// The file on the computer is not the one it listed.
    case changed
    case http(Int)
    /// Something answered, but it is not LocalFlow.
    case notLocalFlow
}

/// GET /api/outbox: a file the computer has for this phone.
public struct OutboxFile: Codable, Sendable, Equatable, Identifiable {
    public let id, name: String
    public let size: Int64
    public init(id: String, name: String, size: Int64) { self.id = id; self.name = name; self.size = size }
}

public struct OfferFile: Codable, Sendable, Equatable {
    public let name: String
    public let size: Int64
    public init(name: String, size: Int64) { self.name = name; self.size = size }
}

public enum OfferState: String, Codable, Sendable { case pending, accepted, denied, expired, canceled }

public struct Offer: Sendable, Equatable {
    public let id: String
    public let state: OfferState
    public init(id: String, state: OfferState) { self.id = id; self.state = state }
}

/// What the PC holds of a file that did not arrive whole. `done` is only sent by versions newer than 1.5.1.
public struct UploadStatus: Codable, Sendable, Equatable {
    public let received: Int64
    public let canceled: Bool
    public let done: Bool?
    public init(received: Int64, canceled: Bool, done: Bool? = nil) { self.received = received; self.canceled = canceled; self.done = done }
}
