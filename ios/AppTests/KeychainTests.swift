import Foundation
import LocalFlowCore
import Testing
@testable import LocalFlow

@Suite(.serialized) struct KeychainTests {
    @Test func setReadReplaceDelete() throws {
        try Keychain.setToken("one")
        #expect(Keychain.token() == "one")
        try Keychain.setToken("two")
        #expect(Keychain.token() == "two")
        try Keychain.setToken(nil)
        #expect(Keychain.token() == nil)
        try Keychain.setToken(nil)
    }

    /// Disconnect takes the key away, and not what is needed to come back as the same device.
    @Test @MainActor func aComputerIsKnownAfterDisconnect() throws {
        let before = Keychain.known()
        defer { try? Keychain.setKnown(before) }
        try Keychain.setKnown([:])
        let app = AppModel(store: PairingStore(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)))
        let pairing = Pairing(pcID: "a1", pcName: "DESKTOP-ONE", deviceID: "d1", phoneName: "iPhone", address: PCAddress(host: "127.0.0.1", port: 9))
        try app.save(pairing, token: "t1")
        #expect(app.showsAcceptHint)
        app.disconnect()
        #expect(app.pairing == nil && Keychain.token() == nil)
        let known = try #require(Keychain.known()["a1"])
        #expect(known == KnownPC(token: "t1", deviceID: "d1", phoneName: "iPhone"))
        try app.save(pairing, token: known.token, isNew: false)
        #expect(app.pairing == pairing && Keychain.token() == "t1" && !app.showsAcceptHint)
        app.disconnect()
    }
}
