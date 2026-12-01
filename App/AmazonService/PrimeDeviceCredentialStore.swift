import Foundation
import Security

/// Stores a complete registration together; it never reuses the LWA profile-token entry.
struct PrimeDeviceCredentialStore: Sendable {
    let read: @Sendable () throws -> PrimeDeviceSession?
    let save: @Sendable (PrimeDeviceSession) throws -> Void
    let remove: @Sendable () throws -> Void

    private struct Record: Codable {
        let version: Int
        let profile: String
        let session: PrimeDeviceSession
    }

    static func keychain() -> Self {
        Self(read: {
            var query = keychainQuery
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess, let bytes = item as? Data,
                  let record = try? JSONDecoder().decode(Record.self, from: bytes),
                  record.version == 1, record.profile == "scriptgod-shield-01d93d5",
                  (try? record.session.validate()) != nil else { throw PrimeDeviceError.credentialStorage }
            return record.session
        }, save: { session in
            try session.validate()
            let bytes = try JSONEncoder().encode(Record(version: 1, profile: "scriptgod-shield-01d93d5", session: session))
            let query = keychainQuery
            let changes = [kSecValueData as String: bytes]
            let status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
            if status == errSecSuccess { return }
            guard status == errSecItemNotFound else { throw PrimeDeviceError.credentialStorage }
            var item = query
            item[kSecValueData as String] = bytes
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let added = SecItemAdd(item as CFDictionary, nil)
            if added == errSecDuplicateItem,
               SecItemUpdate(query as CFDictionary, changes as CFDictionary) == errSecSuccess { return }
            guard added == errSecSuccess else { throw PrimeDeviceError.credentialStorage }
        }, remove: {
            let status = SecItemDelete(keychainQuery as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw PrimeDeviceError.credentialStorage }
        })
    }

    private static var keychainQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "org.playbacklab.amazon.prime-device-session",
         kSecAttrAccount as String: "scriptgod-shield-01d93d5",
         kSecAttrSynchronizable as String: false,
         kSecUseDataProtectionKeychain as String: true]
    }
}
