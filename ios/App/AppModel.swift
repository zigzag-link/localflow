import LocalFlowCore
import SwiftUI

@MainActor @Observable final class AppModel {
    private(set) var pairing: Pairing?
    private(set) var send: SendModel?
    /// True from the moment of pairing until the person has seen how to be asked less.
    var showsAcceptHint = false
    private let store: PairingStore
    let shop = Shop()

    init(store: PairingStore = PairingStore(folder: SharedPaths.container)) {
        self.store = store
        // A pairing without its key (a restored phone) is no use: connect again.
        pairing = Keychain.token() == nil ? nil : store.load()
        connectSend()
    }

    func save(_ new: Pairing, token: String) throws {
        try Keychain.setToken(token)
        try store.save(new)
        pairing = new
        connectSend()
        showsAcceptHint = true
    }

    private func connectSend() {
        guard let pairing, let token = Keychain.token() else { return }
        send = SendModel(pairing: pairing, token: token, shop: shop) { [weak self] in self?.disconnect() }
    }

    func disconnect() {
        try? Keychain.setToken(nil)
        try? store.save(nil)
        pairing = nil
        send?.leave()
        send = nil
        showsAcceptHint = false
    }
}
