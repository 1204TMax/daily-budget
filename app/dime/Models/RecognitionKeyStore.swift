import Foundation
import Security

/// Storage backend for the direct-mode DeepSeek API key. Tests inject an in-memory
/// implementation so they never touch the real Keychain.
@MainActor
protocol RecognitionKeyStoring: AnyObject {
    func read() throws -> Data?
    func write(_ data: Data) throws
    func delete() throws
}

@MainActor
private final class KeychainRecognitionKeyStorage: RecognitionKeyStoring {
    // Same literal prefix convention as MobileSessionStore so the item is handled the same way.
    private static let service = "com.example.personalbudget.recognition-key"
    private static let account = "deepseek-api-key"

    private func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account,
        ]
    }

    func read() throws -> Data? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else { throw RecognitionKeyStore.StoreError.malformedRecord }
            return data
        case errSecItemNotFound:
            return nil
        default:
            throw RecognitionKeyStore.StoreError.keychainStatus(status)
        }
    }

    func write(_ data: Data) throws {
        let query = baseQuery()
        let attributes = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)

        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery()
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw RecognitionKeyStore.StoreError.keychainStatus(addStatus) }
        } else if updateStatus != errSecSuccess {
            throw RecognitionKeyStore.StoreError.keychainStatus(updateStatus)
        }
    }

    func delete() throws {
        let status = SecItemDelete(baseQuery() as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw RecognitionKeyStore.StoreError.keychainStatus(status)
        }
    }
}

/// Keeps the user's own DeepSeek API key in the Keychain so screenshot recognition can run
/// directly against DeepSeek without the hub. The key never leaves the device except inside
/// the Authorization header of the recognition request itself.
@MainActor
public final class RecognitionKeyStore {
    public static let shared = RecognitionKeyStore()

    enum StoreError: LocalizedError {
        case keychainStatus(OSStatus)
        case malformedRecord
        case invalidKey

        var errorDescription: String? {
            switch self {
            case .keychainStatus(let status) where status == errSecInteractionNotAllowed:
                return "请解锁 iPhone 后重试。"
            case .keychainStatus(let status):
                return "本机识别密钥读取失败（\(status)）。请重新保存识别密钥。"
            case .malformedRecord:
                return "本机识别密钥格式无效，请重新保存。"
            case .invalidKey:
                return "识别密钥不能为空。"
            }
        }
    }

    private let storage: RecognitionKeyStoring

    /// Internal so tests can pass an in-memory storage backend.
    init(storage: RecognitionKeyStoring) {
        self.storage = storage
    }

    private convenience init() {
        self.init(storage: KeychainRecognitionKeyStorage())
    }

    /// The stored DeepSeek API key, or nil when direct mode has not been set up.
    public func key() throws -> String? {
        guard let data = try storage.read() else { return nil }
        guard let raw = String(data: data, encoding: .utf8) else {
            throw StoreError.malformedRecord
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StoreError.malformedRecord }
        return trimmed
    }

    /// Whether a key is stored, without exposing it.
    public func hasKey() throws -> Bool {
        try key() != nil
    }

    /// Short masked description for the settings page, e.g. "尾号 abcd"; never the full key.
    public func maskedDescription() throws -> String? {
        guard let value = try key() else { return nil }
        guard value.count >= 4 else { return "已保存" }
        return "已保存（尾号 \(value.suffix(4))）"
    }

    public func store(_ key: String) throws {
        let normalized = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { throw StoreError.invalidKey }
        try storage.write(Data(normalized.utf8))
    }

    public func delete() throws {
        try storage.delete()
    }
}

/// In-memory backend for tests; lives next to the store so tests cannot touch the Keychain.
@MainActor
final class InMemoryRecognitionKeyStorage: RecognitionKeyStoring {
    private var data: Data?

    func read() throws -> Data? { data }
    func write(_ value: Data) { data = value }
    func delete() { data = nil }
}
