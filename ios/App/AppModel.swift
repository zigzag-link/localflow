import LocalFlowCore
import SwiftUI

@MainActor @Observable final class AppModel {
    private(set) var pairing: Pairing?
    /// True from the moment of pairing until the person has seen how to be asked less.
    var showsAcceptHint = false
    private let store: PairingStore

    init(store: PairingStore = PairingStore(folder: SharedPaths.container)) {
        self.store = store
        // A pairing without its key (a restored phone) is no use: connect again.
        pairing = Keychain.token() == nil ? nil : store.load()
    }

    func save(_ new: Pairing, token: String) throws {
        try Keychain.setToken(token)
        try store.save(new)
        pairing = new
        showsAcceptHint = true
    }

    func disconnect() {
        try? Keychain.setToken(nil)
        try? store.save(nil)
        pairing = nil
        showsAcceptHint = false
    }
}
