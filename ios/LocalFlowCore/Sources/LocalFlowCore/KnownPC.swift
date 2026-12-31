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
    /// new. A key is not sent before the computer there gave the ID it belongs to.
    public static func comeBack(to address: PCAddress, known: [String: KnownPC], link: @Sendable (_ token: String?) -> any PCLink) async -> (pairing: Pairing, token: String)? {
        guard !known.isEmpty, let id = try? await link(nil).hello().id, let pc = known[id],
              let name = try? await link(pc.token).me() else { return nil }
        return (Pairing(pcID: id, pcName: name, deviceID: pc.deviceID, phoneName: pc.phoneName, address: address), pc.token)
    }
}
