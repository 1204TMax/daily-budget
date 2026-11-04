import Foundation
import Security

@MainActor
public final class MobileSessionStore {
    public static let shared = MobileSessionStore()

    private static let service = "com.example.personalbudget.mobile-session"
    private static let sessionAccount = "opaque-bearer-session"
    private static let deviceIDAccount = "device-id"

    private struct SessionRecord: Codable {
        let token: String
        let expiresAt: TimeInterval
    }

    enum StoreError: LocalizedError {
        case keychainStatus(OSStatus)
        case malformedRecord
        case invalidToken
        case expiredToken

        var errorDescription: String? {
            switch self {
            case .keychainStatus(let status) where status == errSecInteractionNotAllowed:
                return "请解锁 iPhone 后重试。"
            case .keychainStatus(let status):
                return "本机安全凭证读取失败（\(status)）。请重新连接工作台。"
            case .malformedRecord:
                return "本机安全凭证格式无效，请重新连接工作台。"
            case .invalidToken:
                return "工作台没有返回有效的移动凭证。"
            case .expiredToken:
                return "工作台移动凭证已过期，请重新连接。"
            }
        }
    }

    private init() {}

    /// Returns a valid opaque bearer token. Expired credentials are removed immediately.
    public var currentToken: String? {
        get throws {
            guard let data = try read(account: Self.sessionAccount) else { return nil }
            guard let session = try? JSONDecoder().decode(SessionRecord.self, from: data),
                  !session.token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  session.expiresAt.isFinite else {
                throw StoreError.malformedRecord
            }

            guard session.expiresAt > Date().timeIntervalSince1970 else {
                try delete(account: Self.sessionAccount)
                return nil
            }
            return session.token
        }
    }

    /// A random app installation identifier, not a hardware UDID.
    public var deviceID: String {
        get throws {
            if let data = try read(account: Self.deviceIDAccount) {
                guard let value = String(data: data, encoding: .utf8),
                      let uuid = UUID(uuidString: value) else {
                    throw StoreError.malformedRecord
                }
                return uuid.uuidString.lowercased()
            }

            let value = UUID().uuidString.lowercased()
            do {
                try add(data: Data(value.utf8), account: Self.deviceIDAccount)
                return value
            } catch StoreError.keychainStatus(let status) where status == errSecDuplicateItem {
                guard let existing = try read(account: Self.deviceIDAccount),
                      let string = String(data: existing, encoding: .utf8),
                      let uuid = UUID(uuidString: string) else {
                    throw StoreError.malformedRecord
                }
                return uuid.uuidString.lowercased()
            }
        }
    }

    public func store(token: String, expiresAt: Date) throws {
        let normalizedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedToken.isEmpty else { throw StoreError.invalidToken }
        guard expiresAt.timeIntervalSince1970.isFinite,
              expiresAt > Date() else { throw StoreError.expiredToken }

        let record = SessionRecord(token: normalizedToken, expiresAt: expiresAt.timeIntervalSince1970)
        let data = try JSONEncoder().encode(record)
        try upsert(data: data, account: Self.sessionAccount)
    }

    /// Clears only the bearer credential; the installation ID remains stable across reconnects.
    public func clear() throws {
        try delete(account: Self.sessionAccount)
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account,
        ]
    }

    private func read(account: String) throws -> Data? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else { throw StoreError.malformedRecord }
            return data
        case errSecItemNotFound:
            return nil
        default:
            throw StoreError.keychainStatus(status)
        }
    }

    private func add(data: Data, account: String) throws {
        var query = baseQuery(account: account)
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw StoreError.keychainStatus(status) }
    }

    private func upsert(data: Data, account: String) throws {
        let query = baseQuery(account: account)
        let attributes = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)

        if updateStatus == errSecItemNotFound {
            try add(data: data, account: account)
        } else if updateStatus != errSecSuccess {
            throw StoreError.keychainStatus(updateStatus)
        }
    }

    private func delete(account: String) throws {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw StoreError.keychainStatus(status)
        }
    }
}
