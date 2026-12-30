import Foundation
import Security

/// The Keychain refused; the status is safe to log.
public struct KeychainError: Error, Sendable, Equatable {
    public let status: OSStatus
}

/// Secrets in the user's Keychain, on this Mac only.
public struct KeychainSecretStore: SecretStore {
    private let service: String

    /// `service` separates tests from the real secrets.
    public init(service: String = "app.getgallium.Gallium") {
        self.service = service
    }

    public func secret(_ name: SecretName) throws -> Secret? {
        var query = item(name)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
            throw KeychainError(status: errSecDecode)
        }
        return Secret(value)
    }

    public func save(_ secret: Secret, as name: SecretName) throws {
        let data = [kSecValueData: Data(secret.reveal().utf8)]
        var status = SecItemUpdate(item(name) as CFDictionary, data as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(item(name).merging(data) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public func remove(_ name: SecretName) throws {
        let status = SecItemDelete(item(name) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }

    private func item(_ name: SecretName) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: name.rawValue,
            kSecAttrSynchronizable: false,
        ]
    }
}
