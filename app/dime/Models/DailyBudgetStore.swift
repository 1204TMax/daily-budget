import Combine
import CoreData
import Foundation
import UIKit

@MainActor
final class DailyBudgetStore: ObservableObject {
    static let shared = DailyBudgetStore()
    static let defaultExcludedCategories = "住房,水电煤,话费网费,社保,Rent,Utilities"

    /// Legacy monthly allowance history. The home UI uses `incomeResult` after the switch.
    @Published private(set) var result: DailySavingsResult?
    @Published private(set) var incomeResult: IncomeDailyBudgetResult?
    @Published private(set) var recordedIncomeBySourceDay: [String: Int64] = [:]
    @Published private(set) var error: String?
    @Published private(set) var startDay: String?
    @Published private(set) var todaySpentCents: Int64 = 0
    @Published private(set) var totalDepositCents: Int64?
    @Published private(set) var totalSavedCents: Int64?
    @Published private(set) var fixedFundedCents: Int64?
    @Published private(set) var fixedTargetCents: Int64?
    @Published private(set) var showPendingTotals = true
    @Published private(set) var fixedHasPendingDays = true

    private let defaults = UserDefaults.standard
    private let switchBudgetDayKey = "incomeDailyBudgetSwitchDay"
    private var observers: [NSObjectProtocol] = []
    private var ledgerSubscription: AnyCancellable?
    private var scheduledRefresh: DispatchWorkItem?
    private var refreshInProgress = false
    private var context: NSManagedObjectContext?

    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return value
    }

    var monthlyBudgetCents: Int64 {
        defaults.object(forKey: "dailyMonthlyBudgetCents") == nil
            ? 0
            : Int64(defaults.integer(forKey: "dailyMonthlyBudgetCents"))
    }

    var todayStartingCents: Int64? { incomeResult?.today.livingBudgetCents }
    var todayRemainingCents: Int64? { incomeResult?.today.todayRemainingCents }
    var todayDepositCents: Int64? { incomeResult?.today.depositCents }
    var todaySavedCents: Int64? { incomeResult?.todaySavedLivingCents }

    /// Local manual and screenshot income assigned to the Hub source day used by a budget day.
    func recordedIncomeCents(forSourceDay day: String) -> Int64 {
        recordedIncomeBySourceDay[day] ?? 0
    }

    private init() {}

    func start(context: NSManagedObjectContext) {
        guard self.context == nil else { return }

        self.context = context
        migrateLegacyExclusions()
        for name in [
            NSManagedObjectContext.didSaveObjectsNotification,
            UIApplication.significantTimeChangeNotification,
            UserDefaults.didChangeNotification
        ] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.scheduleRefresh() }
            })
        }
        ledgerSubscription = IncomeSavingsLedger.shared.$totalSavedCents
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.scheduleRefresh() }
        refresh(now: Date())
    }

    func refresh(now: Date = Date()) {
        guard !refreshInProgress, let context else { return }
        refreshInProgress = true
        defer { refreshInProgress = false }

        do {
            let today = DailySavingsCalculator.dayKey(now, calendar: Self.calendar)
            let switchDay = try persistedSwitchDay(today: today)
            guard switchDay <= today else { throw StoreError.switchDayInFuture }
            let switchSourceDay = try Self.sourceDay(forBudgetDay: switchDay)
            let url = try stateURL()
            let baseState: DailySavingsState
            if FileManager.default.fileExists(atPath: url.path) {
                do { baseState = try JSONDecoder().decode(DailySavingsState.self, from: Data(contentsOf: url)) }
                catch { throw DailySavingsError.invalidState }
            } else {
                baseState = DailySavingsState(startDay: switchDay, monthlyBudgetCents: monthlyBudgetCents)
            }

            let switchDate = try Self.date(for: switchDay)
            let legacyMonthStart = try? Self.date(for: "\(baseState.startDay.prefix(7))-01")
            let earliestEventDate = min(legacyMonthStart ?? switchDate, switchDate)

            try persistSourceStartDay(switchSourceDay)
            if defaults.string(forKey: IncomeSavingsLedger.startDayKey) == nil {
                defaults.set(baseState.startDay, forKey: IncomeSavingsLedger.startDayKey)
            }

            let budgetEvents = try events(context: context, from: earliestEventDate, through: now)
            let exclusions = Set((defaults.string(forKey: "dailyExcludedCategories")
                ?? Self.defaultExcludedCategories)
                .split(separator: ",")
                .map { Self.normalized(String($0)) })

            let legacyEvents = budgetEvents.compactMap { event -> DailyAllowanceEvent? in
                guard !event.budgetExcluded, !event.income, event.date <= switchDate else { return nil }
                return event.legacyEvent
            }

            var openingState = baseState
            let legacyAtSwitch = try DailySavingsCalculator.calculate(
                state: &openingState,
                monthlyBudgetCents: monthlyBudgetCents,
                events: legacyEvents,
                now: switchDate,
                calendar: Self.calendar,
                excludedCategories: exclusions
            )
            let openingBuffer = legacyAtSwitch.savedThroughYesterdayCents
            let openingFixed = IncomeSavingsLedger.shared.fixedFundedCents(
                beforeSourceDay: switchSourceDay,
                budgetMonth: String(switchDay.prefix(7))
            )
            let openingDeposit = IncomeSavingsLedger.shared.savedCents(beforeSourceDay: switchSourceDay)

            let expenses = try Self.expenseTotals(in: budgetEvents, excludedNames: exclusions)
            let recordedIncomeBySourceDay = try Self.recordedIncomeTotals(
                in: budgetEvents,
                fromBudgetDay: switchDay,
                throughBudgetDay: today
            )
            todaySpentCents = expenses[today] ?? 0

            var inputs: [IncomeDailyBudgetInput] = []
            for budgetDay in try Self.days(from: switchDay, through: today) {
                let sourceDay = try Self.sourceDay(forBudgetDay: budgetDay)
                let source = IncomeSavingsLedger.shared.sourceDayData(for: sourceDay)
                let recordedIncomeCents = recordedIncomeBySourceDay[sourceDay] ?? 0
                let target: Int64?
                if recordedIncomeCents > 0 {
                    target = try IncomeSavingsLedger.shared.freezeFixedTargetForLocalIncome(
                        forSourceDay: sourceDay,
                        localIncomeCents: recordedIncomeCents
                    )
                } else {
                    target = IncomeSavingsLedger.shared.fixedTargetCents(forSourceDay: sourceDay)
                }
                guard let target else { throw StoreError.incomeStorageUnavailable }
                inputs.append(IncomeDailyBudgetInput(
                    budgetDay: budgetDay,
                    sourceDay: sourceDay,
                    income: .init(
                        coWorkCents: source.coWorkCents,
                        duoCents: source.duoCents,
                        recordedIncomeCents: recordedIncomeCents
                    ),
                    eligibleExpenseCents: expenses[budgetDay] ?? 0,
                    monthlyFixedTargetCents: target
                ))
            }

            let calculated = try IncomeDailyBudgetCalculator.calculate(
                inputs: inputs,
                switchBudgetDay: switchDay,
                openingBufferCents: openingBuffer,
                openingFixedFundingCents: openingFixed,
                throughBudgetDay: today,
                calendar: Self.calendar
            )

            result = legacyAtSwitch
            self.recordedIncomeBySourceDay = recordedIncomeBySourceDay
            incomeResult = calculated
            totalDepositCents = Self.totalDeposits(opening: openingDeposit, days: calculated.days)
            totalSavedCents = calculated.savedLivingThroughTodayCents
            fixedTargetCents = IncomeSavingsLedger.shared.fixedFundingTargetCents
            fixedFundedCents = Self.currentMonthFixedFunding(
                result: calculated,
                switchDay: switchDay,
                throughDay: today,
                openingFixed: openingFixed
            )
            fixedHasPendingDays = fixedFundedCents == nil
            showPendingTotals = totalDepositCents == nil || totalSavedCents == nil
            startDay = baseState.startDay
            error = nil
        } catch {
            incomeResult = nil
            totalDepositCents = nil
            totalSavedCents = nil
            fixedFundedCents = nil
            fixedTargetCents = nil
            showPendingTotals = true
            fixedHasPendingDays = true
            self.error = Self.errorMessage(for: error)
        }
    }

    private func migrateLegacyExclusions() {
        let migrationKey = "dailyBudgetIncludesAIExpenses"
        guard !defaults.bool(forKey: migrationKey) else { return }
        if let saved = defaults.string(forKey: "dailyExcludedCategories") {
            let categories = saved.split(separator: ",")
            let updated = categories.filter { Self.normalized(String($0)) != "ai" }
            if updated.count != categories.count {
                defaults.set(updated.joined(separator: ","), forKey: "dailyExcludedCategories")
            }
        }
        defaults.set(true, forKey: migrationKey)
    }

    private func scheduleRefresh() {
        scheduledRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
        scheduledRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func persistedSwitchDay(today: String) throws -> String {
        if let value = defaults.string(forKey: switchBudgetDayKey) {
            guard Self.isValidDay(value) else { throw StoreError.invalidSwitchDay }
            return value
        }
        defaults.set(today, forKey: switchBudgetDayKey)
        return today
    }

    private func persistSourceStartDay(_ sourceDay: String) throws {
        if let value = defaults.string(forKey: IncomeSavingsLedger.sourceStartDayKey) {
            guard Self.isValidDay(value), value == sourceDay else { throw StoreError.invalidSourceStartDay }
            return
        }
        defaults.set(sourceDay, forKey: IncomeSavingsLedger.sourceStartDayKey)
    }

    private func stateURL() throws -> URL {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("DailySavingsState.json")
    }

    private func events(
        context: NSManagedObjectContext,
        from earliestDate: Date,
        through now: Date
    ) throws -> [BudgetEvent] {
        let metadataRequest = NSFetchRequest<NSManagedObject>(entityName: "QianjiImportMetadata")
        metadataRequest.sortDescriptors = [NSSortDescriptor(key: "generatedAt", ascending: false)]
        metadataRequest.fetchLimit = 1
        let metadata = try context.fetch(metadataRequest).first
        let primary = metadata?.value(forKey: "primaryBookID") as? String
        let namespace = metadata?.value(forKey: "sourceNamespace") as? String

        let transactionRequest = NSFetchRequest<Transaction>(entityName: "Transaction")
        let inBudgetWindow = NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSPredicate(format: "date >= %@", earliestDate as NSDate),
            NSPredicate(format: "date <= %@", now as NSDate)
        ])
        let nativeMissingDate = NSPredicate(format: "qianjiSourceKey == nil AND date == nil")
        transactionRequest.predicate = NSCompoundPredicate(orPredicateWithSubpredicates: [
            inBudgetWindow,
            nativeMissingDate
        ])
        let transactions = try context.fetch(transactionRequest)
        let catalog = QianjiCategoryCatalog.shared
        let byID = Dictionary(transactions.compactMap { transaction in
            transaction.id.map { ($0, transaction) }
        }, uniquingKeysWith: { first, _ in first })

        var projectedSources: [NSDictionary] = []
        var rawSources: [NSDictionary] = []
        if let primary, let namespace {
            let scope = NSPredicate(
                format: "sourceNamespace == %@ AND bookID == %@ AND currencyCode == %@",
                namespace,
                primary,
                "CNY"
            )

            let projectedRequest = NSFetchRequest<NSDictionary>(entityName: "QianjiSourceRecord")
            projectedRequest.resultType = .dictionaryResultType
            projectedRequest.propertiesToFetch = ["projectionID", "budgetExcluded"]
            projectedRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                scope,
                NSPredicate(format: "projectionID != nil")
            ])
            projectedSources = try context.fetch(projectedRequest)

            let rawRequest = NSFetchRequest<NSDictionary>(entityName: "QianjiSourceRecord")
            rawRequest.resultType = .dictionaryResultType
            rawRequest.propertiesToFetch = [
                "budgetExpenseCents", "occurredAt", "categoryName", "budgetExcluded"
            ]
            rawRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                scope,
                NSPredicate(format: "projectionID == nil AND budgetExpenseCents > 0"),
                NSPredicate(format: "occurredAt >= %@ AND occurredAt <= %@", earliestDate as NSDate, now as NSDate)
            ])
            rawSources = try context.fetch(rawRequest)
        }

        func makeEvent(
            date: Date,
            category: String,
            amount: Double,
            income: Bool,
            budgetExcluded: Bool = false,
            isNativeTransaction: Bool = false
        ) throws -> BudgetEvent {
            guard amount.isFinite, amount >= 0,
                  let cents = Int64(exactly: (amount * 100).rounded()) else {
                throw DailySavingsError.invalidAmount
            }
            return BudgetEvent(
                date: date,
                category: category,
                amountCents: cents,
                income: income,
                budgetExcluded: budgetExcluded,
                isNativeTransaction: isNativeTransaction
            )
        }

        var values: [BudgetEvent] = []
        for transaction in transactions where transaction.value(forKey: "qianjiSourceKey") == nil {
            let categoryRecord = transaction.category.flatMap { catalog.record(for: $0) }
            if !transaction.income, let primary, let categoryRecord, categoryRecord.bookId != primary { continue }
            guard let date = transaction.date else { throw DailySavingsError.invalidAmount }
            values.append(try makeEvent(
                date: date,
                category: transaction.category?.name ?? "未分类",
                amount: transaction.amount,
                income: transaction.income,
                isNativeTransaction: true
            ))
        }

        for source in projectedSources {
            guard let id = source["projectionID"] as? UUID,
                  let transaction = byID[id], let date = transaction.date else { continue }
            values.append(try makeEvent(
                date: date,
                category: transaction.category?.name ?? "未分类",
                amount: transaction.amount,
                income: transaction.income,
                budgetExcluded: (source["budgetExcluded"] as? NSNumber)?.boolValue == true
            ))
        }

        for source in rawSources {
            guard let date = source["occurredAt"] as? Date else { continue }
            let amount = (source["budgetExpenseCents"] as? NSNumber)?.int64Value ?? 0
            guard amount > 0 else { continue }
            values.append(BudgetEvent(
                date: date,
                category: source["categoryName"] as? String ?? "未分类",
                amountCents: amount,
                income: false,
                budgetExcluded: (source["budgetExcluded"] as? NSNumber)?.boolValue == true,
                isNativeTransaction: false
            ))
        }
        return values
    }

    private static func expenseTotals(
        in events: [BudgetEvent],
        excludedNames: Set<String>
    ) throws -> [String: Int64] {
        var totals: [String: Int64] = [:]
        for event in events where !event.income && !event.budgetExcluded {
            guard !excludedNames.contains(normalized(event.category)) else { continue }
            let day = DailySavingsCalculator.dayKey(event.date, calendar: Self.calendar)
            try add(event.amountCents, to: &totals[day, default: 0])
        }
        return totals
    }

    private static func recordedIncomeTotals(
        in events: [BudgetEvent],
        fromBudgetDay: String,
        throughBudgetDay: String
    ) throws -> [String: Int64] {
        let incomeEvents = events.compactMap { event -> IncomeDailyRecordedIncomeEvent? in
            guard event.income else { return nil }
            return IncomeDailyRecordedIncomeEvent(
                budgetDay: DailySavingsCalculator.dayKey(event.date, calendar: Self.calendar),
                amountCents: event.amountCents,
                isNativeTransaction: event.isNativeTransaction
            )
        }
        return try IncomeDailyBudgetCalculator.recordedIncomeBySourceDay(
            events: incomeEvents,
            fromBudgetDay: fromBudgetDay,
            throughBudgetDay: throughBudgetDay,
            calendar: Self.calendar
        )
    }

    private static func totalDeposits(
        opening: Int64?,
        days: [IncomeDailyBudgetDayResult]
    ) -> Int64? {
        guard var total = opening else { return nil }
        for day in days {
            guard let deposit = day.depositCents else { return nil }
            let next = total.addingReportingOverflow(deposit)
            guard !next.overflow else { return nil }
            total = next.partialValue
        }
        return total
    }

    private static func currentMonthFixedFunding(
        result: IncomeDailyBudgetResult,
        switchDay: String,
        throughDay: String,
        openingFixed: Int64?
    ) -> Int64? {
        let month = String(throughDay.prefix(7))
        let switchMonth = String(switchDay.prefix(7))
        var funded: Int64
        if month == switchMonth {
            guard let openingFixed else { return nil }
            funded = openingFixed
        } else {
            funded = 0
        }
        for day in result.days where day.budgetDay.hasPrefix(month) {
            guard let reserve = day.fixedReserveCents else { return nil }
            let next = funded.addingReportingOverflow(reserve)
            guard !next.overflow else { return nil }
            funded = next.partialValue
        }
        return funded
    }

    private static func add(_ amount: Int64, to total: inout Int64) throws {
        let next = total.addingReportingOverflow(amount)
        guard !next.overflow else { throw StoreError.arithmeticOverflow }
        total = next.partialValue
    }

    private static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func errorMessage(for error: Error) -> String {
        if let error = error as? StoreError { return error.localizedDescription }
        if let error = error as? DailySavingsError { return error.localizedDescription }
        if error is IncomeDailyBudgetCalculatorError {
            return "每日收益预算数据无效或日期不连续，原记录已保留，请重试。"
        }
        return "每日收益预算暂时无法计算，原记录已保留，请重试。"
    }

    private static func days(from start: String, through end: String) throws -> [String] {
        guard let first = try? date(for: start), let last = try? date(for: end), start <= end else {
            throw StoreError.invalidSwitchDay
        }
        var result: [String] = []
        var cursor = first
        while DailySavingsCalculator.dayKey(cursor, calendar: Self.calendar) <= end {
            result.append(DailySavingsCalculator.dayKey(cursor, calendar: Self.calendar))
            guard let next = Self.calendar.date(byAdding: .day, value: 1, to: cursor) else {
                throw StoreError.invalidSwitchDay
            }
            cursor = next
        }
        guard !result.isEmpty, result.last == end, first <= last else { throw StoreError.invalidSwitchDay }
        return result
    }

    private static func sourceDay(forBudgetDay day: String) throws -> String {
        let date = try Self.date(for: day)
        guard let sourceDate = Self.calendar.date(byAdding: .day, value: -2, to: date) else {
            throw StoreError.invalidSwitchDay
        }
        return DailySavingsCalculator.dayKey(sourceDate, calendar: Self.calendar)
    }

    private static func date(for day: String) throws -> Date {
        guard isValidDay(day) else { throw StoreError.invalidSwitchDay }
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { throw StoreError.invalidSwitchDay }
        var components = DateComponents()
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2]
        components.hour = 0
        components.timeZone = Self.calendar.timeZone
        guard let value = Self.calendar.date(from: components),
              DailySavingsCalculator.dayKey(value, calendar: Self.calendar) == day else {
            throw StoreError.invalidSwitchDay
        }
        return value
    }

    private static func isValidDay(_ value: String) -> Bool {
        guard value.count == 10 else { return false }
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.utf8.allSatisfy { $0 >= 48 && $0 <= 57 } }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month), year > 0 else { return false }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 0
        components.timeZone = Self.calendar.timeZone
        guard let date = Self.calendar.date(from: components) else { return false }
        return DailySavingsCalculator.dayKey(date, calendar: Self.calendar) == value
    }

    private struct BudgetEvent {
        let date: Date
        let category: String
        let amountCents: Int64
        let income: Bool
        let budgetExcluded: Bool
        let isNativeTransaction: Bool

        var legacyEvent: DailyAllowanceEvent {
            DailyAllowanceEvent(
                date: date,
                category: category,
                amountCents: amountCents,
                kind: income ? .income : .expense
            )
        }
    }

    private enum StoreError: Error, LocalizedError {
        case invalidSwitchDay
        case invalidSourceStartDay
        case switchDayInFuture
        case incomeStorageUnavailable
        case arithmeticOverflow

        var errorDescription: String? {
            switch self {
            case .invalidSwitchDay:
                return "每日预算切换日期无效，原记录已保留。"
            case .invalidSourceStartDay:
                return "收益来源起算日期与预算切换日期不一致，原记录已保留。"
            case .switchDayInFuture:
                return "每日预算切换日期晚于当前日期，暂时无法计算。"
            case .incomeStorageUnavailable:
                return "收益记录无法读取，原记录已保留，请重试。"
            case .arithmeticOverflow:
                return "预算金额超出可计算范围，原记录已保留。"
            }
        }
    }
}
