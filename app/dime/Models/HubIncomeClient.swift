import Combine
import Foundation
import CoreData

enum HubIncomeApp: String, CaseIterable, Identifiable {
    case cowork
    case duo

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cowork: return "Co-work"
        case .duo: return "Duo"
        }
    }
}

enum HubIncomeState: Equatable {
    case reported
    case pending
    case unavailable
    case missing
    case unknown
    case failed

    var title: String {
        switch self {
        case .reported: return "已发布"
        case .pending: return "待更新"
        case .unavailable: return "不可用"
        case .missing: return "暂无数据"
        case .unknown: return "状态未知"
        case .failed: return "读取失败"
        }
    }
}

struct HubIncomeReport: Equatable, Identifiable {
    let app: HubIncomeApp
    let reportDate: String?
    let dataDate: String?
    let value: Decimal?
    let display: String?
    let state: HubIncomeState

    var id: String { app.id }

    var amountText: String {
        switch state {
        case .reported:
            if let display, !display.isEmpty { return display }
            guard let value else { return "暂无数据" }
            let formatter = NumberFormatter()
            formatter.numberStyle = .currency
            formatter.currencyCode = "CNY"
            formatter.locale = Locale(identifier: "zh_CN")
            return formatter.string(from: value as NSDecimalNumber) ?? "暂无数据"
        case .pending:
            return "待更新"
        case .unavailable, .missing:
            return "暂无数据"
        case .unknown:
            return "状态未知"
        case .failed:
            return "读取失败"
        }
    }

    var dataDateAndStateText: String {
        let date = dataDate.map { "数据日期 \($0)" } ?? "数据日期暂无"
        return "\(date) · \(state.title)"
    }

    static func missing(app: HubIncomeApp, reportDate: String? = nil) -> HubIncomeReport {
        HubIncomeReport(app: app, reportDate: reportDate, dataDate: nil, value: nil, display: nil, state: .missing)
    }

    static func failed(app: HubIncomeApp) -> HubIncomeReport {
        HubIncomeReport(app: app, reportDate: nil, dataDate: nil, value: nil, display: nil, state: .failed)
    }
}

enum HubIncomePayloadDecoder {
    private struct ReportPayload: Decodable {
        let app: String
        let reportDate: String?
        let cards: [IncomeCard]?
    }

    private struct IncomeCard: Decodable {
        let id: String
        let value: Decimal?
        let display: String?
        let state: String?
        let dataDate: String?
    }

    static func decode(_ data: Data, for app: HubIncomeApp) throws -> HubIncomeReport {
        let payload = try JSONDecoder().decode(ReportPayload.self, from: data)
        guard payload.app == app.rawValue else { throw HubIncomeDecodeError.appMismatch }
        guard let card = payload.cards?.first(where: { $0.id == "proceeds" }) else {
            return .missing(app: app, reportDate: payload.reportDate)
        }

        let dataDate = sourceDataDate(card.dataDate)
        let state: HubIncomeState
        switch card.state {
        case "reported": state = card.value == nil ? .missing : .reported
        case "pending": state = .pending
        case "unavailable": state = .unavailable
        default: state = .unknown
        }

        return HubIncomeReport(
            app: app,
            reportDate: payload.reportDate,
            dataDate: dataDate,
            value: card.value,
            display: card.display,
            state: state
        )
    }

    private static func sourceDataDate(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: "^\\d{4}-\\d{2}-\\d{2}$", options: .regularExpression) != nil else {
            return nil
        }
        return trimmed
    }
}

enum HubIncomeDecodeError: Error {
    case appMismatch
}

private enum HubIncomeClientError: Error {
    case invalidOrigin
    case invalidResponse
    case loginRejected
    case httpStatus(Int)
}

private struct HubLoginPayload: Decodable {
    let authenticated: Bool
    let expiresAt: Double?
}

private func isAllowedHubURL(_ url: URL) -> Bool {
    guard url.scheme?.lowercased() == "https",
          url.host?.lowercased() == "hub.example.com",
          url.user == nil,
          url.password == nil else { return false }
    return url.port == nil || url.port == 443
}

private final class HubRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let destination = request.url,
              isAllowedHubURL(destination),
              response.url.map(isAllowedHubURL) ?? true else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

@MainActor
final class HubIncomeClient: ObservableObject {
    private static let origin = URL(string: "https://hub.example.com")!

    @Published private(set) var isAuthenticated = false
    @Published private(set) var isRefreshing = false
    @Published private(set) var connectionError: String?
    @Published private(set) var reports: [HubIncomeApp: HubIncomeReport] = [:]
    @Published private(set) var isSyncingCategories = false
    @Published private(set) var categorySyncError: String?
    @Published private(set) var mobileSessionError: String?

    private var session: URLSession?
    private var cookieStorage: HTTPCookieStorage?
    private var redirectPolicy: HubRedirectPolicy?
    private var sessionVersion = 0
    private var bearerToken: String?

    init() {
        do {
            if let token = try MobileSessionStore.shared.currentToken {
                bearerToken = token
                session = makeEphemeralSession()
                isAuthenticated = true
            }
        } catch {
            connectionError = "无法读取安全登录状态，请解锁手机后重新连接。"
        }
    }

    func login(password: String) async {
        guard !password.isEmpty else {
            connectionError = "请输入 工作台 密码。"
            return
        }

        do {
            try MobileSessionStore.shared.clear()
        } catch {
            connectionError = "无法更新安全登录状态，请解锁手机后重试。"
            return
        }
        clearSession()
        reports.removeAll()
        connectionError = nil
        let version = sessionVersion
        let activeSession = makeEphemeralSession()
        session = activeSession

        do {
            var request = makeRequest(path: "/api/login", method: "POST")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["password": password])
            defer { request.httpBody = nil }

            let (data, response) = try await perform(request, using: activeSession)
            guard response.statusCode == 200 else { throw HubIncomeClientError.httpStatus(response.statusCode) }
            let payload = try JSONDecoder().decode(HubLoginPayload.self, from: data)
            guard payload.authenticated else { throw HubIncomeClientError.loginRejected }
            guard sessionVersion == version else { return }

            isAuthenticated = true
            await refresh()
            await prepareMobileSession()
            await refreshCategories()
        } catch {
            guard sessionVersion == version else { return }
            clearSession()
            connectionError = loginMessage(for: error)
        }
    }

    func refresh() async {
        guard isAuthenticated, let activeSession = session, !isRefreshing else { return }
        isRefreshing = true
        connectionError = nil
        let version = sessionVersion
        let savingsLedger = IncomeSavingsLedger.shared
        savingsLedger.beginRefresh()
        defer { if sessionVersion == version { isRefreshing = false } }
        for app in HubIncomeApp.allCases {
            guard sessionVersion == version else { return }
            do {
                let request = makeReportRequest(for: app)
                let (data, response) = try await perform(request, using: activeSession)
                guard sessionVersion == version else { return }
                if response.statusCode == 401 {
                    expireAuthentication()
                    return
                }
                guard (200..<300).contains(response.statusCode) else {
                    reports[app] = .failed(app: app)
                    continue
                }
                let report = try HubIncomePayloadDecoder.decode(data, for: app)
                reports[app] = report
                _ = savingsLedger.record(report: report)
            } catch {
                guard sessionVersion == version else { return }
                if case HubIncomeClientError.httpStatus(401) = error {
                    expireAuthentication()
                    return
                }
                reports[app] = .failed(app: app)
            }
        }

        var backfillFailed = false
        for day in savingsLedger.backfillDates() {
            for app in HubIncomeApp.allCases {
                guard sessionVersion == version else { return }
                do {
                    let request = makeReportRequest(for: app, date: day)
                    let (data, response) = try await perform(request, using: activeSession)
                    guard sessionVersion == version else { return }
                    if response.statusCode == 401 {
                        expireAuthentication()
                        return
                    }
                    guard (200..<300).contains(response.statusCode) else {
                        backfillFailed = true
                        continue
                    }
                    let report = try HubIncomePayloadDecoder.decode(data, for: app)
                    _ = savingsLedger.record(report: report)
                } catch {
                    guard sessionVersion == version else { return }
                    backfillFailed = true
                }
            }
        }
        if backfillFailed { savingsLedger.noteRefreshFailure() }
        savingsLedger.refresh()
    }

    func logout() async {
        let activeSession = session
        let version = sessionVersion
        if isAuthenticated, let activeSession {
            let request = makeRequest(path: "/api/logout", method: "POST", body: Data("{}".utf8))
            _ = try? await perform(request, using: activeSession)
        }
        guard sessionVersion == version else { return }
        do {
            try MobileSessionStore.shared.clear()
        } catch {
            connectionError = "安全登录状态未能清除，请解锁手机后重试退出。"
            return
        }
        clearSession()
        reports.removeAll()
        connectionError = nil
    }

    func refreshCategories() async {
        guard isAuthenticated, let activeSession = session, !isSyncingCategories else { return }
        isSyncingCategories = true
        categorySyncError = nil
        let version = sessionVersion
        defer { if sessionVersion == version { isSyncingCategories = false } }
        do {
            let (data, response) = try await perform(makeRequest(path: "/api/qianji/categories"), using: activeSession)
            guard version == sessionVersion else { return }
            if response.statusCode == 401 { expireAuthentication(); return }
            guard response.statusCode == 200 else { throw HubIncomeClientError.httpStatus(response.statusCode) }
            let snapshot = try QianjiCategorySnapshot.decodeAndValidate(data)
            try QianjiCategoryCatalog.shared.apply(snapshot: snapshot, context: DataController.shared.container.viewContext)
        } catch {
            guard version == sessionVersion else { return }
            categorySyncError = (error as? QianjiCategoryCatalogError)?.localizedDescription
                ?? "分类目录暂时无法同步，已保留上次成功的目录。"
        }
    }

    private func prepareMobileSession() async {
        guard isAuthenticated, let activeSession = session else { return }
        let version = sessionVersion
        mobileSessionError = nil
        do {
            let body = try JSONSerialization.data(withJSONObject: ["deviceId": try MobileSessionStore.shared.deviceID])
            let (data, response) = try await perform(makeRequest(path: "/api/mobile/session", method: "POST", body: body), using: activeSession)
            guard version == sessionVersion else { return }
            guard response.statusCode == 201 else { throw HubIncomeClientError.httpStatus(response.statusCode) }
            struct Payload: Decodable { let token: String; let expiresAt: String }
            let payload = try JSONDecoder().decode(Payload.self, from: data)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            guard let expiry = formatter.date(from: payload.expiresAt), expiry > Date() else {
                throw HubIncomeClientError.invalidResponse
            }
            try MobileSessionStore.shared.store(token: payload.token, expiresAt: expiry)
            bearerToken = payload.token
        } catch {
            guard version == sessionVersion else { return }
            mobileSessionError = "后台记账会话未能保存，请在连接设置中重新登录后再使用一键记账。"
        }
    }

    private func makeEphemeralSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpShouldSetCookies = true
        configuration.httpCookieAcceptPolicy = .always
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 35

        let policy = HubRedirectPolicy()
        redirectPolicy = policy
        cookieStorage = configuration.httpCookieStorage
        return URLSession(configuration: configuration, delegate: policy, delegateQueue: nil)
    }

    private func clearSession() {
        sessionVersion += 1
        for cookie in cookieStorage?.cookies(for: Self.origin) ?? [] {
            cookieStorage?.deleteCookie(cookie)
        }
        session?.invalidateAndCancel()
        session = nil
        bearerToken = nil
        cookieStorage = nil
        redirectPolicy = nil
        isAuthenticated = false
        isRefreshing = false
        isSyncingCategories = false
    }

    private func expireAuthentication() {
        var message = "工作台登录已失效，请重新连接。"
        do { try MobileSessionStore.shared.clear() }
        catch { message += "安全缓存未能清理，请解锁手机后重试。" }
        clearSession()
        connectionError = message
    }

    private func makeRequest(
        path: String,
        method: String = "GET",
        queryItems: [URLQueryItem] = [],
        body: Data? = nil
    ) -> URLRequest {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "hub.example.com"
        components.path = path
        components.queryItems = queryItems.isEmpty ? nil : queryItems

        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.httpShouldHandleCookies = true
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearerToken { request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization") }
        if method == "POST" {
            request.setValue(Self.origin.absoluteString, forHTTPHeaderField: "Origin")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        request.httpBody = body
        return request
    }

    private func makeReportRequest(for app: HubIncomeApp, date: String? = nil) -> URLRequest {
        var queryItems = [
            URLQueryItem(name: "app", value: app.rawValue),
            URLQueryItem(name: "type", value: "daily"),
        ]
        if let date { queryItems.append(URLQueryItem(name: "date", value: date)) }
        return makeRequest(path: "/api/report", queryItems: queryItems)
    }

    private func perform(_ request: URLRequest, using activeSession: URLSession) async throws -> (Data, HTTPURLResponse) {
        guard let requestURL = request.url, isAllowedHubURL(requestURL) else {
            throw HubIncomeClientError.invalidOrigin
        }
        let (data, response) = try await activeSession.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              let responseURL = httpResponse.url,
              isAllowedHubURL(responseURL) else {
            throw HubIncomeClientError.invalidResponse
        }
        return (data, httpResponse)
    }

    private func loginMessage(for error: Error) -> String {
        if case HubIncomeClientError.httpStatus(401) = error { return "工作台 密码不正确或登录失败。" }
        if case HubIncomeClientError.httpStatus(403) = error { return "工作台 拒绝了这次登录请求。" }
        if case HubIncomeClientError.loginRejected = error { return "工作台 登录未成功，请检查密码。" }
        if case HubIncomeClientError.invalidOrigin = error { return "连接地址无效。" }
        return "暂时无法连接 工作台，请稍后重试。"
    }
}
