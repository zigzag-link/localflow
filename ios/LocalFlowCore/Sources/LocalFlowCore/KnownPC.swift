import Foundation

/// What is kept of a computer after Disconnect. Coming back with the same key keeps the phone one device in the
/// computer's list: pairing again adds another one there.
public struct KnownPC: Codable, Equatable, Sendable {
    public var token, deviceID, phoneName: String

    public init(token: String, deviceID: String, phoneName: String) {
        self.token = token
        self.deviceID = deviceID
        self.phoneName = phoneName
    }

    /// The pairing with the computer at `address`, when it still trusts the key this phone has for it. nil: pair as
    /// new. Throws when the computer did not answer: pairing then would add this phone a second time.
    /// A key is not sent before the computer there gave the ID it belongs to.
    public static func comeBack(to address: PCAddress, known: [String: KnownPC], link: @Sendable (_ token: String?) -> any PCLink) async throws -> (pairing: Pairing, token: String)? {
        guard !known.isEmpty else { return nil }
        let id = try await link(nil).hello().id
        guard let pc = known[id] else { return nil }
        do {
            let name = try await link(pc.token).me()
            return (Pairing(pcID: id, pcName: name, deviceID: pc.deviceID, phoneName: pc.phoneName, address: address), pc.token)
        } catch PCError.unauthorized { return nil } // trust was removed on the computer
    }
}
