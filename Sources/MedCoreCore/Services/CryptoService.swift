import Foundation
import CryptoKit
import Security

public enum CryptoService {
    public static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    /// AES-GCM provides integrity as well as confidentiality. Keep keys in Keychain, never in files/logs.
    public static func encrypt(_ data: Data, key: SymmetricKey, context: Data = Data()) throws -> Data {
        guard let combined = try AES.GCM.seal(data, using: key, authenticating: context).combined else { throw StoreError.invalidInput }
        return combined
    }
    public static func decrypt(_ data: Data, key: SymmetricKey, context: Data = Data()) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key, authenticating: context)
    }
}

public enum KeychainError: Error { case status(OSStatus), invalidData }
public actor KeychainStore {
    private let service: String
    private let cacheForSession: Bool
    private var sessionValues: [String: Data] = [:]
    public init(service: String = MedCoreRuntimeProfile.keychainService, cacheForSession: Bool = false) {
        self.service = service
        self.cacheForSession = cacheForSession
    }
    public func clearSession() { sessionValues.removeAll() }
    private func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: name]
    }
    func itemNames() throws -> [String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll
        ]
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else { throw KeychainError.status(status) }
        guard let rows = value as? [[String: Any]] else { throw KeychainError.invalidData }
        return rows.compactMap { $0[kSecAttrAccount as String] as? String }
    }
    public func contains(_ name: String) throws -> Bool {
        let status = SecItemCopyMatching(query(name) as CFDictionary, nil)
        if status == errSecItemNotFound { return false }
        guard status == errSecSuccess else { throw KeychainError.status(status) }
        return true
    }
    public func read(_ name: String) throws -> Data? {
        if let cached = sessionValues[name] { return cached }
        var query = query(name)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError.status(status) }
        guard let data = value as? Data else { throw KeychainError.invalidData }
        if cacheForSession { sessionValues[name] = data }
        return data
    }
    public func write(_ data: Data, name: String) throws {
        let query = query(name)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError.status(status) }
        if cacheForSession { sessionValues[name] = data }
    }
    public func remove(_ name: String) throws {
        let status = SecItemDelete(query(name) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError.status(status) }
        sessionValues[name] = nil
    }
}
