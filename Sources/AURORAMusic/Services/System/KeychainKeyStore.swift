import Foundation
import Security

/// Keeps the key in the protected storage of this device. It is not part of backups that are
/// restored on another device.
@MainActor
final class KeychainKeyStore: RecognitionKeyStoring {
    struct Failure: LocalizedError {
        let status: OSStatus
        var errorDescription: String? {
            SecCopyErrorMessageString(status, nil) as String? ?? "Keychain \(status)"
        }
    }

    private let place: [String: Any]

    init(account: String = "audd") {
        place = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "aurora.recognition",
            kSecAttrAccount as String: account,
        ]
    }

    var key: String? {
        var found: CFTypeRef?
        let query = place.merging([kSecReturnData as String: true]) { $1 }
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        guard status == errSecSuccess, let data = found as? Data else {
            if status != errSecItemNotFound { AppLog.online.error("The key could not be read: \(status)") }
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    func save(_ key: String?) throws {
        let removed = SecItemDelete(place as CFDictionary)
        guard removed == errSecSuccess || removed == errSecItemNotFound else { throw Failure(status: removed) }
        guard let key else { return }
        let item = place.merging([
            kSecValueData as String: Data(key.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 }
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw Failure(status: added) }
    }
}
