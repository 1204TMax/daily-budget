import Combine
import CoreData
import Foundation
import UIKit

@MainActor
final class DailyBudgetStore: ObservableObject {
    static let shared = DailyBudgetStore()
    static let defaultExcludedCategories = "住房,水电煤,话费网费,社保,Rent,Utilities"
    static let firstBudgetDayKey = "dailyBudgetFirstDay"

    @Published private(set) var incomeResult: IncomeDailyBudgetResult?
    @Published private(set) var reconciliation: IncomeBudgetReconciliation?
    @Published private(set) var recordedIncomeBySourceDay: [String: Int64] = [:]
    @Published private(set) var error: String?
    @Published private(set) var todaySpentCents: Int64 = 0
    @Published private(set) var fixedTargetCents: Int64?

    private let defaults = UserDefaults.standard
    private var observers: [NSObjectProtocol] = []
    private var ledgerSubscription: AnyCancellable?
    private var ledgerRevisionSubscription: AnyCancellable?
    private var scheduledRefresh: DispatchWorkItem?
    private var refreshInProgress = false
    private var context: NSManagedObjectContext?

    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return value
    }

    var todayStartingCents: Int64? { incomeResult?.today.livingBudgetCents }
    var todayRemainingCents: Int64? { incomeResult?.today.todayRemainingCents }
    var todayDepositCents: Int64? { incomeResult?.today.depositCents }
    /// App Store refunds already deducted from today's living money, for the UI footnote.
    var todayRefundCents: Int64? { incomeResult?.today.refundCents }
    var todaySavedCents: Int64? { reconciliation?.todaySavedCents }
    var totalSavedCents: Int64? { reconciliation?.savedCents }
    var totalDepositCents: Int64? { reconciliation?.depositCents }
    var currentMonthFixedReserveCents: Int64? { reconciliation?.currentMonthFixedReserveCents }
    var currentMonthFixedBalanceCents: Int64? { reconciliation?.currentMonthFixedBalanceCents }

    /// Ledger income assigned to the Hub source day used by its budget day.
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
        // A refund changes living money without changing `totalSavedCents`, so the
        // ledger revision is the only signal that a recompute is due.
        ledgerRevisionSubscription = IncomeSavingsLedger.shared.$revision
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
            let startDay = try budgetStartDay(now: now)
            guard startDay <= today else { throw StoreError.startDayInFuture }
            let startDate = try Self.date(for: startDay)
            let rules = IncomeDailyBudgetRules.configured
            let sourceStartDay = try Self.sourceDay(forBudgetDay: startDay)
            let savingsLedger = IncomeSavingsLedger.shared
            savingsLedger.setBudgetSourceStartDay(sourceStartDay, now: now)

            let budgetEvents = try events(context: context, from: startDate, through: now)
            let exclusions = Set((defaults.string(forKey: "dailyExcludedCategories")
                ?? Self.defaultExcludedCategories)
                .split(separator: ",")
                .map { Self.normalized(String($0)) })
            let expenses = try Self.expenseTotals(in: budgetEvents, excludedNames: exclusions, rules: rules)
            todaySpentCents = expenses.livingCentsByDay[today] ?? 0

            let recordedIncomeBySourceDay = try Self.recordedIncomeTotals(
                in: budgetEvents,
                fromBudgetDay: startDay,
                throughBudgetDay: today
            )
            var inputs: [IncomeDailyBudgetInput] = []
            for budgetDay in try Self.days(from: startDay, through: today) {
                let sourceDay = try Self.sourceDay(forBudgetDay: budgetDay)
                let source = savingsLedger.sourceDayData(for: sourceDay)
                let recordedIncomeCents = recordedIncomeBySourceDay[sourceDay] ?? 0
                let target: Int64?
                if let automaticTarget = try IncomeDailyBudgetCalculator.fixedMonthlyTargetCents(
                    on: budgetDay,
                    calendar: Self.calendar,
                    rules: rules
                ) {
                    target = automaticTarget
                } else if recordedIncomeCents > 0 {
                    target = try savingsLedger.freezeFixedTargetForLocalIncome(
                        forSourceDay: sourceDay,
                        localIncomeCents: recordedIncomeCents
                    )
                } else {
                    target = savingsLedger.fixedTargetCents(forSourceDay: sourceDay)
                }
                guard let target else { throw StoreError.incomeStorageUnavailable }
                inputs.append(IncomeDailyBudgetInput(
                    budgetDay: budgetDay,
                    sourceDay: sourceDay,
                    income: .init(
                        coWorkCents: source.coWorkCents,
                        duoCents: source.duoCents,
                        recordedIncomeCents: recordedIncomeCents,
                        refundCents: try Self.refundCents(from: source)
                    ),
                    eligibleExpenseCents: expenses.livingCentsByDay[budgetDay] ?? 0,
                    monthlyFixedTargetCents: target
                ))
            }

            let calculated = try IncomeDailyBudgetCalculator.calculate(
                inputs: inputs,
                switchBudgetDay: startDay,
                openingBufferCents: 0,
                openingFixedFundingCents: 0,
                throughBudgetDay: today,
                calendar: Self.calendar,
                rules: rules
            )
            let reconciliation = try IncomeDailyBudgetCalculator.reconcile(calculated, expenses: expenses)
            let fixedTarget = try IncomeDailyBudgetCalculator.fixedMonthlyTargetCents(
                on: today, calendar: Self.calendar, rules: rules
            ) ?? savingsLedger.fixedFundingTargetCents

            DailyBudgetWidgetBridge.publish(
                now: now,
                incomeCents: calculated.today.grossIncomeCents,
                spentCents: expenses.livingCentsByDay[today] ?? 0,
                remainingCents: calculated.today.todayRemainingCents
            )
            self.recordedIncomeBySourceDay = recordedIncomeBySourceDay
            incomeResult = calculated
            self.reconciliation = reconciliation
            fixedTargetCents = fixedTarget
            error = nil
        } catch {
            incomeResult = nil
            reconciliation = nil
            recordedIncomeBySourceDay = [:]
            fixedTargetCents = nil
            DailyBudgetWidgetBridge.publish(now: now, incomeCents: nil, spentCents: nil, remainingCents: nil)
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

    /// The first budget day configured for this install, or the day it first
    /// calculated a budget when none is configured.
    private func budgetStartDay(now: Date) throws -> String {
        if let configured = BudgetConfiguration.historyStartBudgetDay {
            return configured
        }
        if let stored = defaults.string(forKey: Self.firstBudgetDayKey) {
            return stored
        }
        let today = DailySavingsCalculator.dayKey(now, calendar: Self.calendar)
        defaults.set(today, forKey: Self.firstBudgetDayKey)
        return today
    }

    private func scheduleRefresh() {
        scheduledRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
        scheduledRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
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
            createdAt: Date? = nil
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
                createdAt: createdAt
            )
        }

        var values: [BudgetEvent] = []
        for transaction in transactions where transaction.value(forKey: "qianjiSourceKey") == nil {
            let categoryRecord = transaction.category.flatMap { catalog.record(for: $0) }
            let categoryName = transaction.category?.name ?? "未分类"
            let isOutsideLivingBook: Bool
            if !transaction.income, let primary, let categoryRecord, categoryRecord.bookId != primary {
                guard QianjiFixedExpense.contains(categoryName) else { continue }
                isOutsideLivingBook = true
            } else {
                isOutsideLivingBook = false
            }
            guard let date = transaction.date else { throw DailySavingsError.invalidAmount }
            values.append(try makeEvent(
                date: date,
                category: categoryName,
                amount: transaction.amount,
                income: transaction.income,
                budgetExcluded: isOutsideLivingBook,
                createdAt: transaction.createdAt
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
                createdAt: nil
            ))
        }
        return values
    }

    private static func expenseTotals(
        in events: [BudgetEvent],
        excludedNames: Set<String>,
        rules: IncomeDailyBudgetRules = .configured
    ) throws -> IncomeBudgetExpenseTotals {
        var totals = IncomeBudgetExpenseTotals()
        for event in events where !event.income {
            try totals.recordExpense(
                cents: event.amountCents,
                budgetDay: DailySavingsCalculator.dayKey(event.date, calendar: Self.calendar),
                recordedDay: event.recordedDay(calendar: Self.calendar),
                isFixed: QianjiFixedExpense.contains(event.category),
                excludedFromLiving: event.budgetExcluded || excludedNames.contains(normalized(event.category)),
                rules: rules
            )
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
                amountCents: event.amountCents
            )
        }
        return try IncomeDailyBudgetCalculator.recordedIncomeBySourceDay(
            events: incomeEvents,
            fromBudgetDay: fromBudgetDay,
            throughBudgetDay: throughBudgetDay,
            calendar: Self.calendar
        )
    }

    /// Refunds follow their app's proceeds report: an app that did not report proceeds
    /// for this source day cannot contribute a refund, so a refund-only card cannot
    /// silently move deposit money.
    private static func refundCents(from source: IncomeSavingsSourceDay) throws -> Int64 {
        let coWorkRefund = source.coWorkCents != nil ? source.coWorkRefundCents : 0
        let duoRefund = source.duoCents != nil ? source.duoRefundCents : 0
        let total = coWorkRefund.addingReportingOverflow(duoRefund)
        guard !total.overflow else { throw StoreError.arithmeticOverflow }
        return total.partialValue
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
        let createdAt: Date?

        func recordedDay(calendar: Calendar) -> String? {
            createdAt.map { DailySavingsCalculator.dayKey($0, calendar: calendar) }
        }
    }

    private enum StoreError: Error, LocalizedError {
        case invalidSwitchDay
        case startDayInFuture
        case incomeStorageUnavailable
        case arithmeticOverflow

        var errorDescription: String? {
            switch self {
            case .invalidSwitchDay:
                return "每日预算日期无效，原记录已保留。"
            case .startDayInFuture:
                return "当前日期早于每日预算起算日，暂时无法计算。"
            case .incomeStorageUnavailable:
                return "收益记录无法读取，原记录已保留，请重试。"
            case .arithmeticOverflow:
                return "预算金额超出可计算范围，原记录已保留。"
            }
        }
    }
}
