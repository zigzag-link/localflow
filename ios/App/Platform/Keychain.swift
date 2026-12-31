import Foundation
import LocalFlowCore
import Security

/// The key this phone got when it was paired, the computers it was paired with, and how many free photos were used:
/// iOS keeps them when the app is deleted. Shared with the share extension through the App Group.
enum Keychain {
    struct Failed: Error { var status: OSStatus }

    private static func item(_ name: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "com.zigzag.localflow.\(name)",
            kSecAttrAccount: "pc",
            kSecAttrAccessGroup: SharedPaths.group,
        ]
    }

    static func setToken(_ token: String?) throws { try set(token, for: "token") }
    static func token() -> String? { text(for: "token") }

    static func setKnown(_ pcs: [String: KnownPC]) throws { try set(String(decoding: JSONEncoder().encode(pcs), as: UTF8.self), for: "known") }
    static func known() -> [String: KnownPC] {
        text(for: "known").flatMap { try? JSONDecoder().decode([String: KnownPC].self, from: Data($0.utf8)) } ?? [:]
    }

    static func setFreeUsed(_ number: Int) throws { try set(String(number), for: "free") }
    static func freeUsed() -> Int { text(for: "free").flatMap(Int.init) ?? 0 }

    private static func set(_ text: String?, for name: String) throws {
        let removed = SecItemDelete(item(name) as CFDictionary)
        guard removed == errSecSuccess || removed == errSecItemNotFound else { throw Failed(status: removed) }
        guard let text else { return }
        var new = item(name)
        new[kSecValueData] = Data(text.utf8)
        // Uploads can go on while the phone is locked.
        new[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let added = SecItemAdd(new as CFDictionary, nil)
        guard added == errSecSuccess else { throw Failed(status: added) }
    }

    private static func text(for name: String) -> String? {
        var query = item(name)
        query[kSecReturnData] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
