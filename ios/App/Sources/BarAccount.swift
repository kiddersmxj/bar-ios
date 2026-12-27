import BarLobby
import Foundation
import Security

/// The BAR account on this phone, in the Keychain (docs/lobby-client.md, In the app): the
/// name, the password, and the install's user ID that BAR's LOGIN carries. Readable after
/// the first unlock, so a lobby sign-in in the background works; Keychain items outlive a
/// reinstall, so the user ID stays the same and BAR sees one install, not a new one each
/// time. The password is never logged.
enum BarAccount {
    private static let service = "bar.lobby.official"

    static var name: String? {
        get { read("name") }
        set { write("name", newValue) }
    }

    static var password: String? {
        get { read("password") }
        set { write("password", newValue) }
    }

    /// Made once with `SpringLobby.newUserID()` and kept.
    static var userID: String {
        if let id = read("userID"), !id.isEmpty { return id }
        let id = SpringLobby.newUserID()
        write("userID", id)
        AppLog.write("BAR account: new user ID for this install")
        return id
    }

    /// A name and password to sign in with, both kept.
    static var saved: (name: String, password: String)? {
        guard let n = name, !n.isEmpty, let p = password, !p.isEmpty else { return nil }
        return (n, p)
    }

    /// Signing out keeps the name for the form and the user ID for good.
    static func forgetPassword() { password = nil }

    /// Test hook (`-BarTestForgetAccount YES`): name and password gone, user ID kept.
    static func forgetAll() {
        name = nil
        password = nil
    }

    // MARK: Keychain

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private static func read(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        guard status == errSecSuccess, let data = out as? Data else {
            if status != errSecItemNotFound { AppLog.write("BAR account: Keychain read \(account) failed (\(status))") }
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func write(_ account: String, _ value: String?) {
        let q = query(account)
        guard let value else {
            SecItemDelete(q as CFDictionary)
            return
        }
        let attrs: [String: Any] = [kSecValueData as String: Data(value.utf8),
                                    kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        var status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(q.merging(attrs) { $1 } as CFDictionary, nil)
        }
        if status != errSecSuccess { AppLog.write("BAR account: Keychain write \(account) failed (\(status))") }
    }
}
