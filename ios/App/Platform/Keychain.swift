import Foundation
import Security

/// The key this phone got when it was paired. Shared with the share extension through the App Group.
enum Keychain {
    struct Failed: Error { var status: OSStatus }

    private static var item: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "com.zigzag.localflow.token",
            kSecAttrAccount: "pc",
            kSecAttrAccessGroup: SharedPaths.group,
        ]
    }

    static func setToken(_ token: String?) throws {
        let removed = SecItemDelete(item as CFDictionary)
        guard removed == errSecSuccess || removed == errSecItemNotFound else { throw Failed(status: removed) }
        guard let token else { return }
        var new = item
        new[kSecValueData] = Data(token.utf8)
        // Uploads can go on while the phone is locked.
        new[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let added = SecItemAdd(new as CFDictionary, nil)
        guard added == errSecSuccess else { throw Failed(status: added) }
    }

    static func token() -> String? {
        var query = item
        query[kSecReturnData] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
