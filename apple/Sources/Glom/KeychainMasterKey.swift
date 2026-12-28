#if canImport(Security)
import Foundation
import Security

public enum MasterKeyError: Error, Equatable {
    case keychain(Int32)
    case invalidKey
    case invalidService
}

/// Stores a separate 256-bit history key per profile in the device Keychain.
public struct KeychainMasterKey: Sendable {
    private let service: String

    public init(service: String = "io.pingvela.history-key.v1") throws {
        guard !service.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MasterKeyError.invalidService
        }
        self.service = service
    }

    private func query(_ profile: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: profile.uuidString.lowercased(),
         kSecUseDataProtectionKeychain as String: true]
    }

    private func withKeychain(_ query: [String: Any], tryLoginIfMissing: Bool = false, operation: ([String: Any]) -> OSStatus) -> OSStatus {
        let status = operation(query)
        #if os(macOS)
        if status == errSecMissingEntitlement || (tryLoginIfMissing && status == errSecItemNotFound) {
            var loginQuery = query
            loginQuery.removeValue(forKey: kSecUseDataProtectionKeychain as String)
            loginQuery.removeValue(forKey: kSecAttrAccessible as String)
            return operation(loginQuery)
        }
        #endif
        return status
    }

    public func load(_ profile: UUID) throws -> Data? {
        var q = query(profile)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = withKeychain(q, tryLoginIfMissing: true) { SecItemCopyMatching($0 as CFDictionary, &result) }
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw MasterKeyError.keychain(status) }
        guard let data = result as? Data, data.count == 32 else { throw MasterKeyError.invalidKey }
        return data
    }

    public func loadOrCreate(_ profile: UUID) throws -> Data {
        if let key = try load(profile) { return key }
        var key = Data(count: 32)
        let randomStatus = key.withUnsafeMutableBytes {
            SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!)
        }
        guard randomStatus == errSecSuccess else { throw MasterKeyError.keychain(randomStatus) }
        return try insert(profile, key)
    }

    /// Imports a recovered key without overwriting an existing profile.
    public func importKey(_ profile: UUID, key: Data) throws {
        guard key.count == 32, try insert(profile, key) == key else { throw MasterKeyError.invalidKey }
    }

    private func insert(_ profile: UUID, _ key: Data) throws -> Data {
        var q = query(profile)
        q[kSecValueData as String] = key
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = withKeychain(q) { SecItemAdd($0 as CFDictionary, nil) }
        if status == errSecDuplicateItem {
            guard let existing = try load(profile) else { throw MasterKeyError.keychain(status) }
            return existing
        }
        guard status == errSecSuccess else { throw MasterKeyError.keychain(status) }
        return key
    }

    /// Permanently removes the key. Delete the corresponding encrypted history first.
    public func delete(_ profile: UUID) throws {
        let status = withKeychain(query(profile), tryLoginIfMissing: true) { SecItemDelete($0 as CFDictionary) }
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw MasterKeyError.keychain(status)
        }
    }
}
#endif
