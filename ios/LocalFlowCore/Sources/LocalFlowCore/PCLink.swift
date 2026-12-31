import Foundation

/// What the app asks of a computer. `PCClient` is the real one.
public protocol PCLink: Sendable {
    func hello() async throws -> Hello
    func requestPairing(code: String, name: String) async throws -> String
    func pairingStatus(requestID: String) async throws -> PairStatus
    func me() async throws -> String
}
