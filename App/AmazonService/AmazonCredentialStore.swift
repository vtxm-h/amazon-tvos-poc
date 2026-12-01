import Foundation
import Security

struct AmazonCredentialStore: Sendable {
    let read: @Sendable () throws -> String?
    let save: @Sendable (String) throws -> Void
    let remove: @Sendable () throws -> Void

    static func keychain(clientID: String) -> Self {
        Self(read: {
            var query = keychainQuery(clientID)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess, let bytes = item as? Data,
                  let value = String(data: bytes, encoding: .utf8) else {
                throw AmazonServiceError.credentialStorage
            }
            return value
        }, save: { value in
            let query = keychainQuery(clientID)
            let data = Data(value.utf8)
            let changes = [kSecValueData as String: data]
            let status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
            if status == errSecSuccess { return }
            guard status == errSecItemNotFound else { throw AmazonServiceError.credentialStorage }

            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let addStatus = SecItemAdd(item as CFDictionary, nil)
            if addStatus == errSecDuplicateItem,
               SecItemUpdate(query as CFDictionary, changes as CFDictionary) == errSecSuccess { return }
            guard addStatus == errSecSuccess else { throw AmazonServiceError.credentialStorage }
        }, remove: {
            let status = SecItemDelete(keychainQuery(clientID) as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw AmazonServiceError.credentialStorage
            }
        })
    }

    private static func keychainQuery(_ clientID: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "org.playbacklab.amazon.lwa.refresh",
            kSecAttrAccount as String: clientID,
            kSecAttrSynchronizable as String: false,
            kSecUseDataProtectionKeychain as String: true
        ]
    }
}
