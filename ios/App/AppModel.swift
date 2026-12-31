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

    /// Takes the address out of a QR code, when it is that of the paired computer. nil: it is. The key is not
    /// sent to an address before the computer there gave the right ID.
    func move(to address: PCAddress) async -> LocalizedStringResource? {
        guard var new = pairing else { return nil }
        let hello = try? await PCClient(address: address, token: nil, transport: URLSessionTransport()).hello()
        guard pairing == new else { return nil }
        guard let hello else { return "The computer did not answer. Check that both are on the same Wi-Fi." }
        guard hello.id == new.pcID else { return "This is another computer. To use it, disconnect in Settings first." }
        new.address = address
        do { try store.save(new) } catch { return "The iPhone could not save the connection. Try again." }
        pairing = new
        send?.move(to: address)
        return nil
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
