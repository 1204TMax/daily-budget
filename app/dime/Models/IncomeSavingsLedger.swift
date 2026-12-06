import Combine
import Foundation

struct IncomeSavingsSourceDay: Equatable {
    let coWorkCents: Int64?
    let duoCents: Int64?
    let coWorkRefundCents: Int64
    let duoRefundCents: Int64

    init(coWorkCents: Int64?, duoCents: Int64?, coWorkRefundCents: Int64 = 0, duoRefundCents: Int64 = 0) {
        self.coWorkCents = coWorkCents
        self.duoCents = duoCents
        self.coWorkRefundCents = coWorkRefundCents
        self.duoRefundCents = duoRefundCents
    }

    /// Proceeds completeness only: a refund does not make a source day reportable.
    var isComplete: Bool { coWorkCents != nil && duoCents != nil }

    var refundCents: Int64 { coWorkRefundCents + duoRefundCents }
}

@MainActor
final class IncomeSavingsLedger: ObservableObject {
    static let shared = IncomeSavingsLedger()
    static let startDayKey = "dailySavingsStartDay"
    static let sourceStartDayKey = "incomeBudgetSourceStartDay"
    private static let historyBackfillStartDayKey = "incomeBudgetHistoryBackfillStartDay"

    @Published private(set) var totalSavedCents: Int64 = 0
    @Published private(set) var lastIncomeDay: String?
    @Published private(set) var pendingDaysCount = 0
    @Published private(set) var error: String?
    @Published private(set) var fixedFundingTargetCents: Int64 = 0
    @Published private(set) var fixedFundedCents: Int64 = 0
    @Published private(set) var fixedFundedTodayCents: Int64 = 0
    @Published private(set) var fixedTodayPending = true
    @Published private(set) var fixedTargetMonthText = ""

    /// Bumped after every persisted mutation so the budget store can recompute on demand.
    @Published private(set) var revision: Int = 0

    private struct Entry: Codable, Equatable {
        let app: String
        let dataDate: String
        let amountCents: Int64

        var key: String { "\(app)|\(dataDate)" }
    }

    /// App Store refunds per app and source day. They are persisted separately from
    /// proceeds so the calculator can allocate deposit and fixed funding on the
    /// pre-refund income while charging the refund in full to living money.
    private struct RefundEntry: Codable, Equatable {
        let app: String
        let dataDate: String
        let amountCents: Int64

        var key: String { "\(app)|\(dataDate)" }
    }

    private struct Cache: Codable {
        var version: Int
        var entries: [Entry]
        var backfillCursorDay: String?
        var fixedTargetHistory: [String: Int64]? = nil
        var fixedDayTargets: [String: Int64]? = nil
        var fixedOpeningFundingCentsByMonth: [String: Int64]? = nil
        var refundEntries: [RefundEntry]? = nil
    }

    private let fileURL: URL?
    private let defaults: UserDefaults
    private let defaultFixedTargetCents: Int64
    private var cache: Cache?
    private var storageError: String?
    private var startDayError: String?
    private var transientError: String?

    init(
        fileURL: URL? = nil,
        userDefaults: UserDefaults = .standard,
        now: Date = Date(),
        defaultFixedTargetCents: Int64 = BudgetConfiguration.defaultFixedFundingTargetCents
    ) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
        defaults = userDefaults
        self.defaultFixedTargetCents = defaultFixedTargetCents
        fixedFundingTargetCents = defaultFixedTargetCents
        loadCache()
        refresh(now: now)
    }

    /// Recomputes the visible total and pending count from the saved source-day entries.
    func refresh(now: Date = Date()) {
        guard let cache, storageError == nil else {
            totalSavedCents = 0
            lastIncomeDay = nil
            pendingDaysCount = 0
            publishError()
            return
        }
        fixedFundingTargetCents = Self.target(for: Self.monthKey(now), history: cache.fixedTargetHistory, defaultCents: defaultFixedTargetCents)
        guard let range = validRange(now: now) else {
            totalSavedCents = 0
            lastIncomeDay = nil
            pendingDaysCount = 0
            publishError()
            return
        }

        let entries = cache.entries.filter { $0.dataDate >= range.start && $0.dataDate <= range.today }
        do {
            let dailyIncome = try Self.dailyIncome(entries)
            totalSavedCents = try Self.total(dailyIncome)
            lastIncomeDay = entries.map(\.dataDate).max()
            let storedKeys = Set(entries.map(\.key))
            updateFixedFunding(dailyIncome: dailyIncome, today: range.today, storedKeys: storedKeys, cache: cache)
            pendingDaysCount = Self.days(from: range.start, through: range.today).reduce(into: 0) { count, day in
                if !HubIncomeApp.allCases.allSatisfy({ storedKeys.contains("\($0.rawValue)|\(day)") }) {
                    count += 1
                }
            }
            publishError()
        } catch {
            totalSavedCents = 0
            lastIncomeDay = nil
            transientError = "收益金额超出安全范围，未能重新计算存款累计。"
            publishError()
        }
    }

    /// Stores only a valid published proceeds value, keyed by app and its source dataDate.
    /// Repeated reports replace that key, so a correction cannot be counted twice.
    @discardableResult
    func record(report: HubIncomeReport, now: Date = Date()) -> Bool {
        guard report.state == .reported else {
            refresh(now: now)
            return false
        }
        guard let dataDate = report.dataDate, let value = report.value else {
            transientError = "已发布收益缺少有效日期或金额，未计入存款。"
            refresh(now: now)
            return false
        }
        guard let range = validRange(now: now) else {
            refresh(now: now)
            return false
        }
        guard Self.isValidDay(dataDate), dataDate >= range.start, dataDate <= range.today else {
            refresh(now: now)
            return false
        }
        guard storageError == nil, let current = cache, fileURL != nil else {
            publishError()
            return false
        }

        do {
            let entry = Entry(app: report.app.rawValue, dataDate: dataDate, amountCents: try Self.amountCents(value))
            var next = current
            if next.fixedDayTargets?[dataDate] == nil {
                var dayTargets = next.fixedDayTargets ?? [:]
                let targetOffset = defaults.string(forKey: Self.sourceStartDayKey) == nil ? 1 : 2
                let targetMonth = Self.offsetDay(dataDate, by: targetOffset).map { String($0.prefix(7)) } ?? String(dataDate.prefix(7))
                dayTargets[dataDate] = Self.target(for: targetMonth, history: current.fixedTargetHistory, defaultCents: defaultFixedTargetCents)
                next.fixedDayTargets = dayTargets
            }
            if let index = next.entries.firstIndex(where: { $0.key == entry.key }) {
                next.entries[index] = entry
            } else {
                next.entries.append(entry)
            }
            next.entries.sort {
                if $0.dataDate != $1.dataDate { return $0.dataDate < $1.dataDate }
                return $0.app < $1.app
            }
            try persist(next)
            cache = next
            transientError = nil
            refresh(now: now)
            revision += 1
            return true
        } catch {
            transientError = "收益存款记录未能保存，原记录已保留，请稍后重试。"
            publishError()
            return false
        }
    }

    /// Stores only a valid published App Store refund, keyed by app and its refund dataDate.
    /// A zero amount is stored on purpose so a correction can clear an earlier refund.
    /// Refunds never join the deposit or fixed-funding math; they are only exposed
    /// through `sourceDayData(for:)` for the budget calculator.
    @discardableResult
    func recordRefund(report: HubIncomeReport, now: Date = Date()) -> Bool {
        guard report.refundState == .reported else {
            refresh(now: now)
            return false
        }
        guard let dataDate = report.refundDataDate, let value = report.refundValue else {
            transientError = "已发布退费缺少有效日期或金额，未从生活费扣除。"
            refresh(now: now)
            return false
        }
        guard let range = validRange(now: now) else {
            refresh(now: now)
            return false
        }
        guard Self.isValidDay(dataDate), dataDate >= range.start, dataDate <= range.today else {
            refresh(now: now)
            return false
        }
        guard storageError == nil, let current = cache, fileURL != nil else {
            publishError()
            return false
        }

        do {
            let cents = try Self.amountCents(value)
            guard cents >= 0 else {
                transientError = "退费金额为负数，未从生活费扣除。"
                refresh(now: now)
                return false
            }
            let entry = RefundEntry(app: report.app.rawValue, dataDate: dataDate, amountCents: cents)
            var next = current
            var refunds = next.refundEntries ?? []
            if let index = refunds.firstIndex(where: { $0.key == entry.key }) {
                refunds[index] = entry
            } else {
                refunds.append(entry)
            }
            refunds.sort {
                if $0.dataDate != $1.dataDate { return $0.dataDate < $1.dataDate }
                return $0.app < $1.app
            }
            next.refundEntries = refunds
            try persist(next)
            cache = next
            transientError = nil
            refresh(now: now)
            revision += 1
            return true
        } catch {
            transientError = "退费记录未能保存，原记录已保留，请稍后重试。"
            publishError()
            return false
        }
    }

    /// Changes the target from the current Beijing month onward. Existing source
    /// days keep the target they were first reserved against.
    func setFixedFundingTarget(cents: Int64, now: Date = Date()) throws {
        guard cents > 0 else { throw LedgerError.invalidTarget }
        guard storageError == nil, let current = cache, fileURL != nil else {
            throw LedgerError.storageUnavailable
        }

        var next = current
        var dayTargets = next.fixedDayTargets ?? [:]
        for day in Set(current.entries.map(\.dataDate)) where dayTargets[day] == nil {
            dayTargets[day] = Self.target(for: String(day.prefix(7)), history: current.fixedTargetHistory, defaultCents: defaultFixedTargetCents)
        }
        next.fixedDayTargets = dayTargets

        var history = next.fixedTargetHistory ?? [:]
        history[Self.monthKey(now)] = cents
        next.fixedTargetHistory = history

        try persist(next)
        cache = next
        transientError = nil
        refresh(now: now)
        revision += 1
    }

    func setBudgetSourceStartDay(_ day: String, now: Date) {
        guard defaults.string(forKey: Self.sourceStartDayKey) != day else { return }
        defaults.set(day, forKey: Self.sourceStartDayKey)
        refresh(now: now)
    }

    var needsBudgetHistoryBackfill: Bool {
        guard let start = defaults.string(forKey: Self.sourceStartDayKey) else { return false }
        return defaults.string(forKey: Self.historyBackfillStartDayKey) != start
    }

    func finishBudgetHistoryBackfill() {
        defaults.set(defaults.string(forKey: Self.sourceStartDayKey), forKey: Self.historyBackfillStartDayKey)
    }

    /// Normally checks the three latest days and a rotating batch of older
    /// incomplete days. A full pass also refreshes refunds on complete days.
    func backfillDates(now: Date = Date(), includeHistory: Bool = false) -> [String] {
        guard storageError == nil, let current = cache else {
            publishError()
            return []
        }
        guard let range = validRange(now: now) else { return [] }

        let allDays = Self.days(from: range.start, through: range.today)
        let recentDays = Array(allDays.suffix(3))
        let olderDays = Array(allDays.dropLast(recentDays.count))
        guard !olderDays.isEmpty else { return recentDays }
        if includeHistory { return recentDays + olderDays }

        let oldKeys = Set(current.entries.map(\.key))
        func isIncomplete(_ day: String) -> Bool {
            HubIncomeApp.allCases.contains { !oldKeys.contains("\($0.rawValue)|\(day)") }
        }
        let cursor = current.backfillCursorDay.flatMap { day in
            olderDays.firstIndex(where: { $0 >= day })
        } ?? 0
        let orderedOlderDays = Array(olderDays[cursor...]) + Array(olderDays[..<cursor])
        let olderCapacity = max(0, 8 - recentDays.count)
        var selectedOlder: [String] = []
        var nextCursor = olderDays.first

        if olderCapacity > 0 {
            for day in orderedOlderDays {
                nextCursor = Self.nextDay(after: day) ?? olderDays.first
                if isIncomplete(day) {
                    selectedOlder.append(day)
                    if selectedOlder.count == olderCapacity { break }
                }
            }
        }

        var next = current
        next.backfillCursorDay = nextCursor
        if next.backfillCursorDay != current.backfillCursorDay {
            do {
                try persist(next)
                cache = next
                transientError = nil
            } catch {
                transientError = "收益补取进度未能保存，原记录已保留。"
                publishError()
                return []
            }
        }
        refresh(now: now)
        return (selectedOlder + recentDays).prefix(8).map { $0 }
    }

    func beginRefresh(now: Date = Date()) {
        transientError = nil
        refresh(now: now)
    }

    /// Returns the persisted, published amounts for one source day.
    /// Missing reports stay optional so backfill can distinguish them from a published zero.
    /// Refunds default to zero because an absent refund card means "no refund that day".
    func sourceDayData(for day: String) -> IncomeSavingsSourceDay {
        guard Self.isValidDay(day), let cache, storageError == nil else {
            return IncomeSavingsSourceDay(coWorkCents: nil, duoCents: nil)
        }
        let entries = cache.entries.filter { $0.dataDate == day }
        let refunds = (cache.refundEntries ?? []).filter { $0.dataDate == day }
        return IncomeSavingsSourceDay(
            coWorkCents: entries.first(where: { $0.app == HubIncomeApp.cowork.rawValue })?.amountCents,
            duoCents: entries.first(where: { $0.app == HubIncomeApp.duo.rawValue })?.amountCents,
            coWorkRefundCents: refunds.first(where: { $0.app == HubIncomeApp.cowork.rawValue })?.amountCents ?? 0,
            duoRefundCents: refunds.first(where: { $0.app == HubIncomeApp.duo.rawValue })?.amountCents ?? 0
        )
    }

    /// The frozen target for a source day, or the effective target for its month when that day
    /// has not yet been recorded. `record` freezes the value on first receipt of that day.
    func fixedTargetCents(forSourceDay day: String) -> Int64? {
        guard Self.isValidDay(day), let cache, storageError == nil else { return nil }
        let targetOffset = defaults.string(forKey: Self.sourceStartDayKey) == nil ? 1 : 2
        let targetMonth = Self.offsetDay(day, by: targetOffset).map { String($0.prefix(7)) } ?? String(day.prefix(7))
        return cache.fixedDayTargets?[day]
            ?? Self.target(for: targetMonth, history: cache.fixedTargetHistory, defaultCents: defaultFixedTargetCents)
    }

    /// Freezes the effective target for a source day that has local income even
    /// before either Hub product reports. It does not create a product entry.
    func freezeFixedTargetForLocalIncome(
        forSourceDay day: String,
        localIncomeCents: Int64
    ) throws -> Int64? {
        guard Self.isValidDay(day), localIncomeCents >= 0 else {
            throw LedgerError.invalidAmount
        }
        guard storageError == nil, let current = cache, fileURL != nil,
              let target = fixedTargetCents(forSourceDay: day) else {
            return nil
        }
        guard localIncomeCents > 0 else { return target }
        if let frozen = current.fixedDayTargets?[day] { return frozen }

        var next = current
        var dayTargets = next.fixedDayTargets ?? [:]
        dayTargets[day] = target
        next.fixedDayTargets = dayTargets
        try persist(next)
        cache = next
        return target
    }

    /// Recreates the legacy 50% income-savings opening using only source days before the switch.
    /// This keeps the old gross history while letting the new daily rule own switch day onward.
    func savedCents(beforeSourceDay day: String) -> Int64? {
        guard Self.isValidDay(day), let cache, storageError == nil else { return nil }
        guard let start = defaults.string(forKey: Self.startDayKey), Self.isValidDay(start) else {
            return cache.entries.contains(where: { $0.dataDate < day }) ? nil : 0
        }
        guard start < day else { return 0 }
        let entries = cache.entries.filter { $0.dataDate >= start && $0.dataDate < day }
        do { return try Self.total(Self.dailyIncome(entries)) }
        catch { return nil }
    }

    /// Reads confirmed opening funds and legacy contributions before the switch.
    /// It deliberately applies the original gross-income rule only to earlier source days.
    func fixedFundedCents(beforeSourceDay day: String, budgetMonth month: String) -> Int64? {
        guard Self.isValidDay(day), Self.isValidMonth(month), let cache, storageError == nil else { return nil }
        let confirmedOpening = cache.fixedOpeningFundingCentsByMonth?[month] ?? 0
        guard let start = defaults.string(forKey: Self.startDayKey), Self.isValidDay(start) else {
            return cache.entries.contains(where: { $0.dataDate < day }) ? nil : confirmedOpening
        }
        guard start < day else { return confirmedOpening }
        let entries = cache.entries.filter {
            $0.dataDate >= start && $0.dataDate < day && $0.dataDate.hasPrefix(month)
        }
        do {
            let dailyIncome = try Self.dailyIncome(entries)
            let monthDate = Self.date(for: "\(month)-01")!
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            let daysInMonth = Int64(calendar.range(of: .day, in: .month, for: monthDate)!.count)
            var funded = confirmedOpening
            for sourceDay in dailyIncome.keys.sorted() {
                let income = max(0, dailyIncome[sourceDay]!)
                let afterSavings = income - income / 2
                let target = cache.fixedDayTargets?[sourceDay]
                    ?? Self.target(for: month, history: cache.fixedTargetHistory, defaultCents: defaultFixedTargetCents)
                let dayNumber = Int64(sourceDay.suffix(2))!
                let dailyTarget = target / daysInMonth + (dayNumber <= target % daysInMonth ? 1 : 0)
                let contribution = min(afterSavings, dailyTarget, max(0, target - funded))
                let next = funded.addingReportingOverflow(contribution)
                guard !next.overflow else { return nil }
                funded = next.partialValue
            }
            return funded
        } catch {
            return nil
        }
    }

    func noteRefreshFailure() {
        transientError = "部分历史收益日报暂时无法补取，待更新日期会保留并在后续刷新时重试。"
        publishError()
    }

    private func loadCache() {
        guard let fileURL else {
            storageError = "无法定位收益存款记录文件，原记录未修改。"
            publishError()
            return
        }
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            cache = Cache(version: 1, entries: [], backfillCursorDay: nil)
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let loaded = try JSONDecoder().decode(Cache.self, from: data)
            guard Self.isValidCache(loaded) else { throw LedgerError.invalidCache }
            cache = loaded
        } catch {
            cache = nil
            storageError = "收益存款记录无法读取，原文件已保留，未覆盖。"
            publishError()
        }
    }

    private func persist(_ value: Cache) throws {
        guard let fileURL else { throw LedgerError.storageUnavailable }
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(value)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUnlessOpen])
    }

    private func validRange(now: Date) -> (start: String, today: String)? {
        let today = Self.dayKey(now)
        let sourceStart = defaults.string(forKey: Self.sourceStartDayKey)
        let upperBound = sourceStart == nil ? today : (Self.offsetDay(today, by: -2) ?? "")
        let start = sourceStart ?? defaults.string(forKey: Self.startDayKey)
        guard let start, Self.isValidDay(start), Self.isValidDay(upperBound), start <= upperBound else {
            startDayError = "存款起算日尚未设置或无效，暂未累计收益。"
            publishError()
            return nil
        }
        startDayError = nil
        publishError()
        return (start, upperBound)
    }

    private func publishError() {
        error = storageError ?? transientError ?? startDayError
    }

    private static func defaultFileURL() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("IncomeSavingsLedger.json", isDirectory: false)
    }

    private static func isValidCache(_ cache: Cache) -> Bool {
        let targetHistory = cache.fixedTargetHistory ?? [:]
        let dayTargets = cache.fixedDayTargets ?? [:]
        let openingFunding = cache.fixedOpeningFundingCentsByMonth ?? [:]
        let refundEntries = cache.refundEntries ?? []
        guard openingFunding.allSatisfy({ isValidMonth($0.key) && $0.value >= 0 }),
              targetHistory.allSatisfy({ isValidMonth($0.key) && $0.value > 0 }),
              dayTargets.allSatisfy({ isValidDay($0.key) && $0.value > 0 }) else { return false }
        guard cache.version == 1,
              cache.entries.allSatisfy({
                  HubIncomeApp(rawValue: $0.app) != nil && isValidDay($0.dataDate)
              }),
              Set(cache.entries.map(\.key)).count == cache.entries.count else { return false }
        guard refundEntries.allSatisfy({
                  HubIncomeApp(rawValue: $0.app) != nil && isValidDay($0.dataDate) && $0.amountCents >= 0
              }),
              Set(refundEntries.map(\.key)).count == refundEntries.count else { return false }
        return cache.backfillCursorDay.map(isValidDay) ?? true
    }

    private static func isValidMonth(_ value: String) -> Bool {
        value.count == 7 && isValidDay("\(value)-01")
    }

    private static func amountCents(_ value: Decimal) throws -> Int64 {
        let number = NSDecimalNumber(decimal: value)
        guard number != NSDecimalNumber.notANumber, number.doubleValue.isFinite else {
            throw LedgerError.invalidAmount
        }
        var input = value
        var scaled = Decimal()
        let multiplyResult = NSDecimalMultiplyByPowerOf10(&scaled, &input, 2, .plain)
        guard multiplyResult != .overflow && multiplyResult != .underflow else {
            throw LedgerError.invalidAmount
        }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        let cents = NSDecimalNumber(decimal: rounded)
        guard cents.compare(NSDecimalNumber(value: Int64.min)) != .orderedAscending,
              cents.compare(NSDecimalNumber(value: Int64.max)) != .orderedDescending else {
            throw LedgerError.invalidAmount
        }
        return cents.int64Value
    }

    private static func dailyIncome(_ entries: [Entry]) throws -> [String: Int64] {
        var totals: [String: Int64] = [:]
        let grouped = Dictionary(grouping: entries, by: \.dataDate)
        for day in grouped.keys.sorted() {
            var dailyIncome: Int64 = 0
            for entry in grouped[day] ?? [] {
                let next = dailyIncome.addingReportingOverflow(entry.amountCents)
                guard !next.overflow else { throw LedgerError.arithmeticOverflow }
                dailyIncome = next.partialValue
            }
            totals[day] = dailyIncome
        }
        return totals
    }

    private static func total(_ dailyIncome: [String: Int64]) throws -> Int64 {
        var total: Int64 = 0
        for day in dailyIncome.keys.sorted() {
            let amount = dailyIncome[day]!
            let next = total.addingReportingOverflow(amount / 2)
            guard !next.overflow else { throw LedgerError.arithmeticOverflow }
            total = next.partialValue
        }
        return max(0, total)
    }

    private func updateFixedFunding(
        dailyIncome: [String: Int64],
        today: String,
        storedKeys: Set<String>,
        cache: Cache
    ) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let todayDate = Self.date(for: today)!
        let daysInMonth = Int64(calendar.range(of: .day, in: .month, for: todayDate)!.count)
        let month = String(today.prefix(7))
        var funded: Int64 = 0
        var fundedToday: Int64 = 0
        for day in dailyIncome.keys.sorted() where day.hasPrefix(month) {
            let income = max(0, dailyIncome[day]!)
            let afterSavings = income - income / 2
            // Spread the remaining cents across the first days; a fully funded
            // month totals exactly the target instead of drifting on rounding.
            let dayNumber = Int64(day.suffix(2))!
            let target = cache.fixedDayTargets?[day]
                ?? Self.target(for: String(day.prefix(7)), history: cache.fixedTargetHistory, defaultCents: defaultFixedTargetCents)
            let dailyTarget = target / daysInMonth + (dayNumber <= target % daysInMonth ? 1 : 0)
            let contribution = min(afterSavings, dailyTarget, max(0, target - funded))
            funded += contribution
            if day == today { fundedToday = contribution }
        }
        fixedFundedCents = funded
        fixedFundedTodayCents = fundedToday
        fixedTodayPending = !HubIncomeApp.allCases.allSatisfy { storedKeys.contains("\($0.rawValue)|\(today)") }
        let nextMonth = calendar.date(byAdding: .month, value: 1, to: todayDate)!
        fixedTargetMonthText = "\(calendar.component(.month, from: nextMonth))月"
    }

    private static func isValidDay(_ value: String) -> Bool {
        guard let parts = dayParts(value), parts.year >= 1, parts.month >= 1, parts.month <= 12, parts.day >= 1 else {
            return false
        }
        let leapYear = parts.year % 4 == 0 && (parts.year % 100 != 0 || parts.year % 400 == 0)
        let monthLengths = [31, leapYear ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        return parts.day <= monthLengths[parts.month - 1]
    }

    private static func dayKey(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private static func monthKey(_ date: Date) -> String {
        String(dayKey(date).prefix(7))
    }

    private static func target(for month: String, history: [String: Int64]?, defaultCents: Int64) -> Int64 {
        guard let history,
              let effectiveMonth = history.keys.filter({ $0 <= month }).max(),
              let target = history[effectiveMonth] else {
            return defaultCents
        }
        return target
    }

    private static func date(for day: String) -> Date? {
        guard let dateParts = dayParts(day), isValidDay(day) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        var components = DateComponents()
        components.year = dateParts.year
        components.month = dateParts.month
        components.day = dateParts.day
        components.hour = 12
        components.timeZone = calendar.timeZone
        guard let result = calendar.date(from: components), dayKey(result) == day else { return nil }
        return result
    }

    private static func dayParts(_ value: String) -> (year: Int, month: Int, day: Int)? {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.utf8.allSatisfy { $0 >= 48 && $0 <= 57 } }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        return (year, month, day)
    }

    private static func days(from start: String, through end: String) -> [String] {
        guard let first = date(for: start), let last = date(for: end), start <= end else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        var result: [String] = []
        var cursor = first
        while dayKey(cursor) <= dayKey(last) {
            result.append(dayKey(cursor))
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }

    private static func nextDay(after day: String) -> String? {
        offsetDay(day, by: 1)
    }

    private static func offsetDay(_ day: String, by offset: Int) -> String? {
        guard let date = date(for: day) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        guard let adjusted = calendar.date(byAdding: .day, value: offset, to: date) else { return nil }
        return dayKey(adjusted)
    }

    private enum LedgerError: Error {
        case invalidCache
        case storageUnavailable
        case invalidAmount
        case invalidTarget
        case arithmeticOverflow
    }
}
