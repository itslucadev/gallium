import Core
import Foundation
import Security

protocol VoiceprintStore: Sendable {
    func load() throws -> [Voiceprint]
    /// Replaces all of them; none removes the entry.
    func save(_ prints: [Voiceprint]) throws
}

/// Voiceprints in one item of the user's login Keychain: encrypted, readable by Gallium only, not synchronized.
struct KeychainVoiceprintStore: VoiceprintStore {
    let service: String

    private var item: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: "voiceprints",
            kSecAttrSynchronizable: false,
        ]
    }

    func load() throws -> [Voiceprint] {
        var result: CFTypeRef?
        let query = item.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        try check(status)
        guard let data = result as? Data else { return [] }
        return (try? JSONDecoder().decode([Voiceprint].self, from: data)) ?? []
    }

    func save(_ prints: [Voiceprint]) throws {
        if prints.isEmpty {
            let status = SecItemDelete(item as CFDictionary)
            return try check(status == errSecItemNotFound ? errSecSuccess : status)
        }
        let data = [kSecValueData: try JSONEncoder().encode(prints)]
        var status = SecItemUpdate(item as CFDictionary, data as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(item.merging(data) { $1 } as CFDictionary, nil) }
        try check(status)
    }

    private func check(_ status: OSStatus) throws {
        if status != errSecSuccess { throw Problem.unexpected(detail: "voiceprint, Keychain status \(status)") }
    }
}
