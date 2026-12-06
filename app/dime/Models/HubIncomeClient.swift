#if !HUB_INCOME_MODEL_ONLY
import Combine
import CoreData
#endif
import Foundation

enum HubIncomeApp: String, CaseIterable, Identifiable, Sendable {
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

enum HubIncomeState: Equatable, Sendable {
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

struct HubIncomeReport: Equatable, Identifiable, Sendable {
    let app: HubIncomeApp
    let reportDate: String?
    let dataDate: String?
    let value: Decimal?
    let display: String?
    let state: HubIncomeState
    /// App Store refunds for the source day, reported by the hub's `refunds` card.
    let refundValue: Decimal?
    let refundState: HubIncomeState
    let refundDataDate: String?

    init(
        app: HubIncomeApp,
        reportDate: String?,
        dataDate: String?,
        value: Decimal?,
        display: String?,
        state: HubIncomeState,
        refundValue: Decimal? = nil,
        refundState: HubIncomeState = .missing,
        refundDataDate: String? = nil
    ) {
        self.app = app
        self.reportDate = reportDate
        self.dataDate = dataDate
        self.value = value
        self.display = display
        self.state = state
        self.refundValue = refundValue
        self.refundState = refundState
        self.refundDataDate = refundDataDate
    }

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

    var amountWithoutCurrencySymbolText: String {
        guard state == .reported, let value else { return "金额待确认" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: value as NSDecimalNumber) ?? "金额不可用"
    }

    var dataDateAndStateText: String {
        let date = dataDate.map { "数据日期 \($0)" } ?? "数据日期暂无"
        return "\(date) · \(state.title)"
    }

    /// Only a published refund with a valid source day and amount becomes cents.
    /// A zero value is valid on purpose: it clears an earlier refund for that day.
    var refundCents: Int64? {
        guard refundState == .reported,
              let refundDataDate,
              Self.isValidDay(refundDataDate),
              let refundValue,
              let cents = Self.cents(from: refundValue) else { return nil }
        return cents
    }

    static func missing(app: HubIncomeApp, reportDate: String? = nil) -> HubIncomeReport {
        HubIncomeReport(app: app, reportDate: reportDate, dataDate: nil, value: nil, display: nil, state: .missing)
    }

    static func failed(app: HubIncomeApp, reportDate: String? = nil) -> HubIncomeReport {
        HubIncomeReport(app: app, reportDate: reportDate, dataDate: nil, value: nil, display: nil, state: .failed)
    }

    /// Converts a hub amount into integer cents with the same rounding the ledger
    /// applies, so the report and the persisted entry never disagree by a cent.
    static func cents(from value: Decimal) -> Int64? {
        let number = NSDecimalNumber(decimal: value)
        guard number != NSDecimalNumber.notANumber, number.doubleValue.isFinite else { return nil }
        var input = value
        var scaled = Decimal()
        let multiplyResult = NSDecimalMultiplyByPowerOf10(&scaled, &input, 2, .plain)
        guard multiplyResult != .overflow && multiplyResult != .underflow else { return nil }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        let cents = NSDecimalNumber(decimal: rounded)
        guard cents.compare(NSDecimalNumber(value: Int64.min)) != .orderedAscending,
              cents.compare(NSDecimalNumber(value: Int64.max)) != .orderedDescending else { return nil }
        return cents.int64Value
    }

    static func isValidDay(_ value: String) -> Bool {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.utf8.allSatisfy { $0 >= 48 && $0 <= 57 } }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              year >= 1, (1...12).contains(month), day >= 1 else { return false }
        let leapYear = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let monthLengths = [31, leapYear ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        return day <= monthLengths[month - 1]
    }
}

struct HubIncomeDaySnapshot: Equatable, Sendable {
    let day: String
    let reports: [HubIncomeApp: HubIncomeReport]
    let totalCents: Int64?
    /// Published App Store refunds for this source day. They are reported next to
    /// the net proceeds subtotal so the budget can deduct them without changing it.
    let totalRefundCents: Int64?
    let isComplete: Bool
    let hasPublishedIncome: Bool

    init(day: String, reports: [HubIncomeApp: HubIncomeReport]) {
        self.day = day
        var completeReports: [HubIncomeApp: HubIncomeReport] = [:]
        for app in HubIncomeApp.allCases {
            completeReports[app] = reports[app] ?? .missing(app: app, reportDate: day)
        }
        self.reports = completeReports

        var total: Int64 = 0
        var refundTotal: Int64 = 0
        var complete = true
        var hasPublished = false
        var overflowed = false
        var refundOverflowed = false
        for app in HubIncomeApp.allCases {
            guard let report = completeReports[app], report.app == app else {
                complete = false
                continue
            }
            if report.refundDataDate == day, let refundCents = report.refundCents, !refundOverflowed {
                let (nextRefundTotal, refundOverflow) = refundTotal.addingReportingOverflow(refundCents)
                if refundOverflow {
                    refundOverflowed = true
                } else {
                    refundTotal = nextRefundTotal
                }
            }
            guard report.state == .reported,
                  report.dataDate == day,
                  let value = report.value,
                  let cents = HubIncomeReport.cents(from: value) else {
                complete = false
                continue
            }
            hasPublished = true
            guard !overflowed else { continue }
            let (nextTotal, overflow) = total.addingReportingOverflow(cents)
            guard !overflow else {
                overflowed = true
                continue
            }
            total = nextTotal
        }
        totalCents = overflowed ? nil : total
        totalRefundCents = refundOverflowed ? nil : refundTotal
        isComplete = complete
        hasPublishedIncome = hasPublished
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

    static func decode(_ data: Data, for app: HubIncomeApp, requestedDay: String? = nil) throws -> HubIncomeReport {
        let payload = try JSONDecoder().decode(ReportPayload.self, from: data)
        guard payload.app == app.rawValue else { throw HubIncomeDecodeError.appMismatch }
        if let requestedDay, payload.reportDate != requestedDay {
            throw HubIncomeDecodeError.reportDateMismatch
        }

        let proceedsCard = payload.cards?.first(where: { $0.id == "proceeds" })
        let refundsCard = payload.cards?.first(where: { $0.id == "refunds" })

        // Proceeds stay a net-income card: its source day drives `dataDate` and its
        // published amount drives `value`, exactly as before refunds existed.
        // A refund card without a proceeds card still yields a report so the refund
        // can be recorded while the day's proceeds remain unknown.
        return HubIncomeReport(
            app: app,
            reportDate: payload.reportDate,
            dataDate: sourceDataDate(proceedsCard?.dataDate),
            value: proceedsCard?.value,
            display: proceedsCard?.display,
            state: state(for: proceedsCard),
            refundValue: refundsCard?.value,
            refundState: state(for: refundsCard),
            refundDataDate: sourceDataDate(refundsCard?.dataDate)
        )
    }

    /// Maps one hub card to a display state. A missing card and a reported card
    /// without an amount both mean "no data"; only a reported amount counts.
    private static func state(for card: IncomeCard?) -> HubIncomeState {
        guard let card else { return .missing }
        switch card.state {
        case "reported": return card.value == nil ? .missing : .reported
        case "pending": return .pending
        case "unavailable": return .unavailable
        default: return .unknown
        }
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
    case reportDateMismatch
}

#if !HUB_INCOME_MODEL_ONLY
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
          url.host?.lowercased() == HubConfiguration.host,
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
    @Published private(set) var isAuthenticated = false
    @Published private(set) var isRefreshing = false
    @Published private(set) var connectionError: String?
    @Published private(set) var reports: [HubIncomeApp: HubIncomeReport] = [:]
    @Published private(set) var dayReportsByDay: [String: [HubIncomeApp: HubIncomeReport]] = [:]
    @Published private(set) var loadedDayRequests: Set<String> = []
    @Published private(set) var refreshingDays: Set<String> = []
    @Published private(set) var isSyncingCategories = false
    @Published private(set) var categorySyncError: String?
    @Published private(set) var mobileSessionError: String?

    private var session: URLSession?
    private var cookieStorage: HTTPCookieStorage?
    private var redirectPolicy: HubRedirectPolicy?
    private var sessionVersion = 0
    private var bearerToken: String?
    private var recordedIncomeAmounts: [String: Decimal] = [:]
    /// Refunds are cached separately from proceeds so a day that reports both never
    /// overwrites the other cache entry, and a zero refund still records once.
    private var recordedRefundAmounts: [String: Decimal] = [:]

    private struct DayRefreshTask {
        let id: UUID
        let task: Task<[HubIncomeApp: HubIncomeReport], Never>
    }

    private var dayRefreshTasks: [String: DayRefreshTask] = [:]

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
            if !QianjiCategoryCatalog.shared.isLoaded { await refreshCategories() }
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
                _ = recordReportedIncomeIfNeeded(report)
                cacheLatestReport(report)
            } catch {
                guard sessionVersion == version else { return }
                if case HubIncomeClientError.httpStatus(401) = error {
                    expireAuthentication()
                    return
                }
                reports[app] = .failed(app: app)
            }
        }

        let backfillHistory = savingsLedger.needsBudgetHistoryBackfill
        let dates = savingsLedger.backfillDates(includeHistory: backfillHistory)
        var backfillFailed = false
        for day in dates {
            guard sessionVersion == version, !Task.isCancelled else { return }
            let dayReports = await loadReports(for: day, using: activeSession, version: version)
            guard sessionVersion == version else { return }
            for app in HubIncomeApp.allCases {
                let report = dayReports[app] ?? .failed(app: app, reportDate: day)
                if report.state == .failed { backfillFailed = true }
            }
        }
        if backfillFailed {
            savingsLedger.noteRefreshFailure()
        } else if backfillHistory, !dates.isEmpty, !Task.isCancelled {
            savingsLedger.finishBudgetHistoryBackfill()
        }
        savingsLedger.refresh()
    }

    func daySnapshot(for day: String) -> HubIncomeDaySnapshot {
        var reports = dayReportsByDay[day] ?? [:]
        for app in HubIncomeApp.allCases {
            if let report = reports[app], isConfirmed(report, for: app, on: day) { continue }
            if let persisted = persistedReport(for: app, on: day) {
                reports[app] = persisted
            }
        }
        return HubIncomeDaySnapshot(day: day, reports: reports)
    }

    func hasLoadedDay(_ day: String) -> Bool {
        loadedDayRequests.contains(day)
    }

    func refresh(day: String) async {
        guard Self.isValidReportDay(day), isAuthenticated, let activeSession = session else { return }
        _ = await loadReports(for: day, using: activeSession, version: sessionVersion)
    }

    private func loadReports(
        for day: String,
        using activeSession: URLSession,
        version: Int
    ) async -> [HubIncomeApp: HubIncomeReport] {
        if let existing = dayRefreshTasks[day] {
            let result = await existing.task.value
            if sessionVersion == version, isAuthenticated {
                publishDayReports(result, for: day)
            }
            return result
        }

        let id = UUID()
        refreshingDays.insert(day)
        let task = Task<[HubIncomeApp: HubIncomeReport], Never> { @MainActor [weak self] in
            guard let self else { return [HubIncomeApp: HubIncomeReport]() }
            return await self.fetchReports(for: day, using: activeSession, version: version)
        }
        dayRefreshTasks[day] = DayRefreshTask(id: id, task: task)
        let result = await task.value
        if dayRefreshTasks[day]?.id == id {
            dayRefreshTasks[day] = nil
            refreshingDays.remove(day)
        }
        if sessionVersion == version, isAuthenticated {
            publishDayReports(result, for: day)
        }
        return result
    }

    private func fetchReports(
        for day: String,
        using activeSession: URLSession,
        version: Int
    ) async -> [HubIncomeApp: HubIncomeReport] {
        var result: [HubIncomeApp: HubIncomeReport] = [:]
        for app in HubIncomeApp.allCases {
            guard sessionVersion == version else { return result }
            do {
                let (data, response) = try await perform(makeReportRequest(for: app, date: day), using: activeSession)
                guard sessionVersion == version else { return result }
                if response.statusCode == 401 {
                    expireAuthentication()
                    return result
                }
                guard (200..<300).contains(response.statusCode) else {
                    result[app] = .failed(app: app, reportDate: day)
                    continue
                }
                result[app] = try HubIncomePayloadDecoder.decode(data, for: app, requestedDay: day)
            } catch {
                guard sessionVersion == version else { return result }
                if case HubIncomeClientError.httpStatus(401) = error {
                    expireAuthentication()
                    return result
                }
                result[app] = .failed(app: app, reportDate: day)
            }
        }
        return result
    }

    private func publishDayReports(_ reports: [HubIncomeApp: HubIncomeReport], for day: String) {
        var cached = dayReportsByDay[day] ?? [:]
        for app in HubIncomeApp.allCases {
            let incoming = reports[app] ?? .failed(app: app, reportDate: day)
            let report: HubIncomeReport
            if isConfirmed(incoming, for: app, on: day) {
                report = incoming
            } else if let previous = cached[app], isConfirmed(previous, for: app, on: day) {
                report = previous
            } else if let persisted = persistedReport(for: app, on: day) {
                report = persisted
            } else {
                report = incoming
            }
            cached[app] = report
            _ = recordReportedIncomeIfNeeded(incoming)
            _ = recordReportedIncomeIfNeeded(report)
        }
        dayReportsByDay[day] = cached
        loadedDayRequests.insert(day)
    }

    private func isConfirmed(_ report: HubIncomeReport, for app: HubIncomeApp, on day: String) -> Bool {
        report.app == app && HubIncomeDaySnapshot(day: day, reports: [app: report]).hasPublishedIncome
    }

    private func persistedReport(for app: HubIncomeApp, on day: String) -> HubIncomeReport? {
        let source = IncomeSavingsLedger.shared.sourceDayData(for: day)
        let cents = app == .cowork ? source.coWorkCents : source.duoCents
        let refundCents = app == .cowork ? source.coWorkRefundCents : source.duoRefundCents
        // `sourceDayData` reports an absent refund as zero, so only a positive stored
        // refund is reconstructed; zero and absent are the same deduction (none).
        guard cents != nil || refundCents > 0 else { return nil }
        return HubIncomeReport(
            app: app,
            reportDate: day,
            dataDate: cents == nil ? nil : day,
            value: cents.map { Decimal($0) / Decimal(100) },
            display: nil,
            state: cents == nil ? .missing : .reported,
            refundValue: refundCents > 0 ? Decimal(refundCents) / Decimal(100) : nil,
            refundState: refundCents > 0 ? .reported : .missing,
            refundDataDate: refundCents > 0 ? day : nil
        )
    }

    /// Persists the proceeds and the refund of one card group independently: either
    /// half can be missing while the other is already published.
    @discardableResult
    private func recordReportedIncomeIfNeeded(_ report: HubIncomeReport) -> Bool {
        let recordedProceeds = recordProceedsIfNeeded(report)
        let recordedRefund = recordRefundIfNeeded(report)
        return recordedProceeds || recordedRefund
    }

    private func recordProceedsIfNeeded(_ report: HubIncomeReport) -> Bool {
        guard report.state == .reported,
              let dataDate = report.dataDate,
              let value = report.value else { return false }
        let key = "proceeds|\(report.app.rawValue)|\(dataDate)"
        if recordedIncomeAmounts[key] == value { return true }
        guard IncomeSavingsLedger.shared.record(report: report) else { return false }
        recordedIncomeAmounts[key] = value
        return true
    }

    private func recordRefundIfNeeded(_ report: HubIncomeReport) -> Bool {
        guard report.refundState == .reported,
              let refundDataDate = report.refundDataDate,
              let value = report.refundValue else { return false }
        let key = "\(report.app.rawValue)|\(refundDataDate)"
        if recordedRefundAmounts[key] == value { return true }
        guard IncomeSavingsLedger.shared.recordRefund(report: report) else { return false }
        recordedRefundAmounts[key] = value
        return true
    }

    private func cacheLatestReport(_ report: HubIncomeReport) {
        let cacheDay = report.state == .reported ? (report.dataDate ?? report.reportDate) : report.reportDate
        guard let cacheDay, Self.isValidReportDay(cacheDay) else { return }
        var cached = dayReportsByDay[cacheDay] ?? [:]
        let previousIsConfirmed = cached[report.app].map {
            isConfirmed($0, for: report.app, on: cacheDay)
        } ?? false
        if isConfirmed(report, for: report.app, on: cacheDay) || !previousIsConfirmed {
            cached[report.app] = report
        }
        dayReportsByDay[cacheDay] = cached
    }

    private static func isValidReportDay(_ day: String) -> Bool {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        guard let timeZone = TimeZone(identifier: "Asia/Shanghai") else { return false }
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let date = formatter.date(from: day), formatter.string(from: date) == day else { return false }
        let today = formatter.string(from: Date())
        return day <= today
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
        for request in dayRefreshTasks.values { request.task.cancel() }
        dayRefreshTasks.removeAll()
        loadedDayRequests.removeAll()
        refreshingDays.removeAll()
        dayReportsByDay.removeAll()
        recordedIncomeAmounts.removeAll()
        recordedRefundAmounts.removeAll()
        for cookie in cookieStorage?.cookies(for: HubConfiguration.origin) ?? [] {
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
        components.host = HubConfiguration.host
        components.path = path
        components.queryItems = queryItems.isEmpty ? nil : queryItems

        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.httpShouldHandleCookies = true
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearerToken { request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization") }
        if method == "POST" {
            request.setValue(HubConfiguration.origin.absoluteString, forHTTPHeaderField: "Origin")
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
#endif
