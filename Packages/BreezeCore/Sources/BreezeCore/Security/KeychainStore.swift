import Foundation
import Security

// MARK: - Keychain Error & Fail-Safe Outcome

public enum KeychainError: Error, Equatable, Sendable {
    case itemNotFound
    case transientFailure(OSStatus)
    case accessDenied(OSStatus)
    case corruptData
    case encodingFailed
    case unexpectedStatus(OSStatus)

    /// Returns `true` when the failure is likely temporary (e.g. device still locked before first unlock
    /// or transient Security daemon contention), meaning persisted credentials must NOT be deleted.
    public var isTransient: Bool {
        switch self {
        case .transientFailure:
            return true
        case .unexpectedStatus(let status):
            return KeychainStore.isTransientStatus(status)
        default:
            return false
        }
    }
}

public enum KeychainReadOutcome<Value: Sendable>: Sendable {
    case found(Value)
    case notFound
    case corruptData(Data)
    case transientFailure(OSStatus)
}

// MARK: - Keychain Backend Abstraction

public protocol KeychainStorageBackend: Sendable {
    func read(service: String, account: String, accessGroup: String?) throws -> Data?
    func write(_ data: Data, service: String, account: String, accessGroup: String?) throws
    func delete(service: String, account: String, accessGroup: String?) throws
    func deleteAll(service: String, accessGroup: String?) throws
}

/// Hardware-backed iOS Keychain backend locked to `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`
/// (supports background audio & BGTask execution while preventing iCloud backup/sync migration).
public struct SystemKeychainBackend: KeychainStorageBackend, Sendable {
    public init() {}

    private func baseQuery(service: String, account: String?, accessGroup: String?) -> [CFString: Any] {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrSynchronizable: kCFBooleanFalse as Any
        ]
        if let account {
            query[kSecAttrAccount] = account
        }
        if let accessGroup, !accessGroup.isEmpty {
            query[kSecAttrAccessGroup] = accessGroup
        }
        return query
    }

    public func read(service: String, account: String, accessGroup: String?) throws -> Data? {
        var query = baseQuery(service: service, account: account, accessGroup: accessGroup)
        query[kSecReturnData] = kCFBooleanTrue
        query[kSecMatchLimit] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else {
                throw KeychainError.corruptData
            }
            return data
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainStore.mapStatus(status)
        }
    }

    public func write(_ data: Data, service: String, account: String, accessGroup: String?) throws {
        let searchQuery = baseQuery(service: service, account: account, accessGroup: accessGroup)
        let updateAttributes: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(searchQuery as CFDictionary, updateAttributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus != errSecItemNotFound {
            throw KeychainStore.mapStatus(updateStatus)
        }

        var addQuery = searchQuery
        addQuery[kSecValueData] = data
        addQuery[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainStore.mapStatus(addStatus)
        }
    }

    public func delete(service: String, account: String, accessGroup: String?) throws {
        let query = baseQuery(service: service, account: account, accessGroup: accessGroup)
        let status = SecItemDelete(query as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound {
            return
        }
        throw KeychainStore.mapStatus(status)
    }

    public func deleteAll(service: String, accessGroup: String?) throws {
        let query = baseQuery(service: service, account: nil, accessGroup: accessGroup)
        let status = SecItemDelete(query as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound {
            return
        }
        throw KeychainStore.mapStatus(status)
    }
}

/// Thread-safe in-memory backend for unit tests and Fail-Safe fault injection.
public final class InMemoryKeychainBackend: KeychainStorageBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Data] = [:]
    private var injectedReadStatus: OSStatus?
    private var injectedWriteStatus: OSStatus?

    public init() {}

    public func setInjectedReadError(_ status: OSStatus?) {
        lock.lock()
        defer { lock.unlock() }
        injectedReadStatus = status
    }

    public func setInjectedWriteError(_ status: OSStatus?) {
        lock.lock()
        defer { lock.unlock() }
        injectedWriteStatus = status
    }

    private func compositeKey(service: String, account: String, accessGroup: String?) -> String {
        "\(accessGroup ?? "")|\(service)|\(account)"
    }

    public func read(service: String, account: String, accessGroup: String?) throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        if let status = injectedReadStatus {
            throw KeychainStore.mapStatus(status)
        }
        return storage[compositeKey(service: service, account: account, accessGroup: accessGroup)]
    }

    public func write(_ data: Data, service: String, account: String, accessGroup: String?) throws {
        lock.lock()
        defer { lock.unlock() }
        if let status = injectedWriteStatus {
            throw KeychainStore.mapStatus(status)
        }
        storage[compositeKey(service: service, account: account, accessGroup: accessGroup)] = data
    }

    public func delete(service: String, account: String, accessGroup: String?) throws {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: compositeKey(service: service, account: account, accessGroup: accessGroup))
    }

    public func deleteAll(service: String, accessGroup: String?) throws {
        lock.lock()
        defer { lock.unlock() }
        let prefix = "\(accessGroup ?? "")|\(service)|"
        storage = storage.filter { !$0.key.hasPrefix(prefix) }
    }
}

// MARK: - KeychainStore

/// Fail-Safe hardware-encrypted key-value store backed by iOS Keychain Services.
/// Uses `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` exclusively and never deletes
/// persisted records on transient Keychain/Secure Enclave errors.
public final class KeychainStore: Sendable {
    public let service: String
    public let accessGroup: String?
    private let backend: any KeychainStorageBackend

    public static let defaultService = "\(BreezeBuildInfo.bundleIdentifier).keychain"

    public init(
        service: String = KeychainStore.defaultService,
        accessGroup: String? = nil,
        backend: any KeychainStorageBackend = SystemKeychainBackend()
    ) {
        self.service = service
        self.accessGroup = accessGroup
        self.backend = backend
    }

    public static func isTransientStatus(_ status: OSStatus) -> Bool {
        switch status {
        case errSecInteractionNotAllowed,
             errSecNotAvailable,
             errSecAuthFailed,
             errSecUserCanceled,
             errSecIO,
             errSecDiskFull,
             errSecAllocate:
            return true
        default:
            return false
        }
    }

    public static func mapStatus(_ status: OSStatus) -> KeychainError {
        if status == errSecItemNotFound {
            return .itemNotFound
        }
        if isTransientStatus(status) {
            return .transientFailure(status)
        }
        if status == errSecMissingEntitlement || status == errSecDuplicateItem {
            return .accessDenied(status)
        }
        if status == errSecDecode {
            return .corruptData
        }
        return .unexpectedStatus(status)
    }

    // MARK: - Raw Data APIs

    public func readData(forKey key: String) throws -> Data? {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return try backend.read(service: service, account: trimmed, accessGroup: accessGroup)
    }

    public func writeData(_ data: Data, forKey key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw KeychainError.encodingFailed }
        try backend.write(data, service: service, account: trimmed, accessGroup: accessGroup)
    }

    public func delete(forKey key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try backend.delete(service: service, account: trimmed, accessGroup: accessGroup)
    }

    public func clearAll() throws {
        try backend.deleteAll(service: service, accessGroup: accessGroup)
    }

    public func contains(key: String) -> Bool {
        (try? readData(forKey: key)) != nil
    }

    // MARK: - String Convenience APIs

    public func readString(forKey key: String) throws -> String? {
        guard let data = try readData(forKey: key) else { return nil }
        guard let text = String(data: data, encoding: .utf8) else {
            throw KeychainError.corruptData
        }
        return text
    }

    public func writeString(_ value: String, forKey key: String) throws {
        guard let data = value.data(using: .utf8) else {
            throw KeychainError.encodingFailed
        }
        try writeData(data, forKey: key)
    }

    // MARK: - Codable & Fail-Safe APIs

    public func writeCodable<Value: Encodable>(_ value: Value, forKey key: String) throws {
        let encoder = JSONEncoder()
        let data: Data
        do {
            data = try encoder.encode(value)
        } catch {
            throw KeychainError.encodingFailed
        }
        try writeData(data, forKey: key)
    }

    public func readCodable<Value: Decodable & Sendable>(_ type: Value.Type, forKey key: String) throws -> Value? {
        guard let data = try readData(forKey: key) else { return nil }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw KeychainError.corruptData
        }
    }

    /// Fail-Safe Codable reader that distinguishes between transient Keychain unavailability
    /// and permanently corrupt payloads.
    /// - Parameter deleteIfPermanentlyCorrupt: If `true`, removes only the single corrupted record
    ///   when JSON decoding fails; NEVER deletes on transient Keychain errors.
    public func readCodableFailSafe<Value: Decodable & Sendable>(
        _ type: Value.Type,
        forKey key: String,
        deleteIfPermanentlyCorrupt: Bool = false
    ) -> KeychainReadOutcome<Value> {
        do {
            guard let data = try readData(forKey: key) else {
                return .notFound
            }
            if data.isEmpty {
                if deleteIfPermanentlyCorrupt {
                    try? delete(forKey: key)
                }
                return .corruptData(data)
            }
            do {
                let decoded = try JSONDecoder().decode(type, from: data)
                return .found(decoded)
            } catch {
                if deleteIfPermanentlyCorrupt {
                    try? delete(forKey: key)
                }
                return .corruptData(data)
            }
        } catch let err as KeychainError {
            switch err {
            case .itemNotFound:
                return .notFound
            case .transientFailure(let status):
                return .transientFailure(status)
            case .corruptData:
                if deleteIfPermanentlyCorrupt {
                    try? delete(forKey: key)
                }
                return .corruptData(Data())
            case .accessDenied(let status), .unexpectedStatus(let status):
                return .transientFailure(status)
            case .encodingFailed:
                return .corruptData(Data())
            }
        } catch {
            return .transientFailure(errSecInternalError)
        }
    }
}
