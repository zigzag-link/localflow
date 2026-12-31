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
}
