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
    case http(Int)
    /// Something answered, but it is not LocalFlow.
    case notLocalFlow
}
