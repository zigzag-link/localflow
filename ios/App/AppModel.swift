import LocalFlowCore
import SwiftUI

@MainActor @Observable final class AppModel {
    private(set) var pairing: Pairing?
    private(set) var send: SendModel?
    private(set) var receive: ReceiveModel?
    /// True from the moment of pairing until the person has seen how to be asked less.
    var showsAcceptHint = false
    private let store: PairingStore
    let shop = Shop()
    let updates = Updates()

    init(store: PairingStore = PairingStore(folder: SharedPaths.container)) {
        self.store = store
        try? Data((Bundle.main.preferredLocalizations.first ?? "").utf8).write(to: SharedPaths.language)
        // A pairing without its key (a restored phone) is no use: connect again.
        pairing = Keychain.token() == nil ? nil : store.load()
        if let pairing, let token = Keychain.token() { remember(pairing, token: token) } // paired before the app kept these
        connect()
    }

    /// `isNew`: false when this computer trusted the phone already.
    func save(_ new: Pairing, token: String, isNew: Bool = true) throws {
        try Keychain.setToken(token)
        try store.save(new)
        pairing = new
        remember(new, token: token)
        connect()
        showsAcceptHint = isNew
    }

    /// When this fails, the phone only pairs as new the next time.
    private func remember(_ pairing: Pairing, token: String) {
        var known = Keychain.known()
        let pc = KnownPC(token: token, deviceID: pairing.deviceID, phoneName: pairing.phoneName)
        guard known.updateValue(pc, forKey: pairing.pcID) != pc else { return }
        try? Keychain.setKnown(known)
    }

    private func connect() {
        guard let pairing, let token = Keychain.token() else { return }
        let place = PCPlace(pairing.address)
        send = SendModel(pairing: pairing, place: place, token: token, shop: shop, findComputer: { [weak self] in await self?.findComputer() }) { [weak self] in self?.disconnect() }
        receive?.leave()
        receive = ReceiveModel(place: place, token: token, pcID: pairing.pcID)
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

    /// The router may have given the computer another address.
    private func findComputer() async {
        guard let pairing, let address = await AddressFinder().find(pairing.pcID, before: pairing.address), self.pairing == pairing else { return }
        _ = await move(to: address)
    }

    func disconnect() {
        try? Keychain.setToken(nil)
        try? store.save(nil)
        pairing = nil
        send?.leave()
        send = nil
        receive?.leave()
        receive = nil
        showsAcceptHint = false
    }
}
