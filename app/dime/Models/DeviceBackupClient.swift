import CryptoKit
import Foundation

/// Personal fork: uploads the daily backup to the hub over a pinned-origin
/// ephemeral session, mirroring the receipt capture network guards.
@MainActor
final class DeviceBackupClient {
    static let origin = URL(string: "https://hub.example.com")!

    struct BackupMeta: Codable, Equatable {
        let v: Int
        let appVersion: String
        let build: String
        let backupDate: String
        let transactions: Int
        let sourceRecords: Int
        let sha256: String
    }

    struct BackupListItem: Identifiable, Equatable {
        let id: Int
        let createdAt: Date
        let sizeBytes: Int
        let meta: BackupMeta?
    }

    enum ClientError: LocalizedError, Equatable {
        case sessionMissing
        case httpStatus(Int, String?)
        case network(String)
        case responseInvalid

        var errorDescription: String? {
            switch self {
            case .sessionMissing:
                return "尚未连接工作台，连接后即可自动备份。"
            case .httpStatus(let status, _):
                switch status {
                case 401:
                    return "工作台凭证未包含备份权限，请在连接设置里重新登录一次。"
                case 403:
                    return "工作台拒绝了这次备份，请重新登录工作台。"
                case 413:
                    return "备份包超出服务器上限，未上传。"
                case 429:
                    return "今天已经备份过多次，明天会继续自动备份。"
                default:
                    return "工作台暂时无法备份（\(status)），稍后会自动重试。"
                }
            case .network(let reason):
                return "暂时无法连接工作台备份服务（\(reason)），稍后会自动重试。"
            case .responseInvalid:
                return "工作台返回了无法理解的备份响应，原数据未受影响。"
            }
        }

        /// True when re-logging into the hub would fix the failure.
        var needsReconnect: Bool {
            switch self {
            case .httpStatus(let status, _): return status == 401 || status == 403
            default: return false
            }
        }
    }

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 120
        return URLSession(configuration: configuration, delegate: RedirectPolicy(), delegateQueue: nil)
    }()

    // MARK: - API

    /// Returns the server-assigned backup id.
    @discardableResult
    func upload(_ package: DeviceBackup.PackedBackup) async throws -> Int {
        guard let token = try? MobileSessionStore.shared.currentToken, !token.isEmpty else {
            throw ClientError.sessionMissing
        }
        let meta = BackupMeta(
            v: 1,
            appVersion: package.manifest.appVersion,
            build: package.manifest.build,
            backupDate: package.manifest.backupDate,
            transactions: package.manifest.transactions,
            sourceRecords: package.manifest.sourceRecords,
            sha256: SHA256.hash(data: package.data).map { String(format: "%02x", $0) }.joined()
        )
        guard let metaJSON = try? JSONEncoder().encode(meta) else { throw ClientError.responseInvalid }
        var request = Self.makeRequest(path: "/api/mobile/backup", token: token)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue(String(data: metaJSON, encoding: .utf8), forHTTPHeaderField: "X-Backup-Meta")
        let (data, response) = try await perform(request, body: package.data)
        guard (200..<300).contains(response.statusCode) else {
            throw ClientError.httpStatus(response.statusCode, Self.errorCode(from: data))
        }
        struct Stored: Decodable { let stored: Bool; let backupId: Int }
        guard let stored = try? JSONDecoder().decode(Stored.self, from: data), stored.stored else {
            throw ClientError.responseInvalid
        }
        return stored.backupId
    }

    func list() async throws -> [BackupListItem] {
        guard let token = try? MobileSessionStore.shared.currentToken, !token.isEmpty else {
            throw ClientError.sessionMissing
        }
        let request = Self.makeRequest(path: "/api/mobile/backup", token: token)
        let (data, response) = try await perform(request, body: nil)
        guard (200..<300).contains(response.statusCode) else {
            throw ClientError.httpStatus(response.statusCode, Self.errorCode(from: data))
        }
        struct Payload: Decodable {
            struct Row: Decodable {
                let id: Int
                let createdAt: Double
                let sizeBytes: Int
                let meta: BackupMeta?
            }
            let backups: [Row]
        }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            throw ClientError.responseInvalid
        }
        return payload.backups.map {
            BackupListItem(id: $0.id, createdAt: Date(timeIntervalSince1970: $0.createdAt / 1000), sizeBytes: $0.sizeBytes, meta: $0.meta)
        }
    }

    func download(id: Int) async throws -> (data: Data, meta: BackupMeta?) {
        guard let token = try? MobileSessionStore.shared.currentToken, !token.isEmpty else {
            throw ClientError.sessionMissing
        }
        let request = Self.makeRequest(path: "/api/mobile/backup?id=\(id)", token: token)
        let (data, response) = try await perform(request, body: nil)
        guard (200..<300).contains(response.statusCode) else {
            throw ClientError.httpStatus(response.statusCode, Self.errorCode(from: data))
        }
        let meta = response.value(forHTTPHeaderField: "X-Backup-Meta")
            .flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONDecoder().decode(BackupMeta.self, from: $0) }
        return (data, meta)
    }

    // MARK: - Plumbing

    private static func makeRequest(path: String, token: String) -> URLRequest {
        var components = URLComponents()
        components.scheme = "https"
        components.host = origin.host
        components.path = path
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(origin.absoluteString, forHTTPHeaderField: "Origin")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private static func errorCode(from data: Data) -> String? {
        struct Payload: Decodable { let code: String? }
        return (try? JSONDecoder().decode(Payload.self, from: data))?.code
    }

    private func perform(_ request: URLRequest, body: Data?) async throws -> (Data, HTTPURLResponse) {
        guard let requestURL = request.url, Self.isAllowedHubURL(requestURL) else {
            throw ClientError.network("地址无效")
        }
        let result: (Data, URLResponse)
        do {
            if let body {
                result = try await session.upload(for: request, from: body)
            } else {
                result = try await session.data(for: request)
            }
        } catch {
            throw ClientError.network(error.localizedDescription)
        }
        guard let httpResponse = result.1 as? HTTPURLResponse,
              httpResponse.url.map(Self.isAllowedHubURL) ?? true else {
            throw ClientError.responseInvalid
        }
        return (result.0, httpResponse)
    }

    private nonisolated static func isAllowedHubURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == origin.host,
              url.user == nil, url.password == nil else { return false }
        return url.port == nil || url.port == 443
    }

    private final class RedirectPolicy: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            guard let destination = request.url,
                  DeviceBackupClient.isAllowedHubURL(destination),
                  response.url.map(DeviceBackupClient.isAllowedHubURL) ?? true else {
                completionHandler(nil)
                return
            }
            completionHandler(request)
        }
    }
}
