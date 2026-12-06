import Foundation

/// An absent report contributes zero to the calculation until that app reports.
/// Hub proceeds are already net of App Store refunds, so `refundCents` is the
/// separately published refund amount for the same source day.
public struct IncomeDailyIncomeSnapshot: Equatable {
    public let coWorkCents: Int64?
    public let duoCents: Int64?
    public let recordedIncomeCents: Int64
    public let refundCents: Int64

    public init(
        coWorkCents: Int64? = nil,
        duoCents: Int64? = nil,
        recordedIncomeCents: Int64 = 0,
        refundCents: Int64 = 0
    ) {
        self.coWorkCents = coWorkCents
        self.duoCents = duoCents
        self.recordedIncomeCents = recordedIncomeCents
        self.refundCents = refundCents
    }

    /// Proceeds completeness only: a refund does not make a source day reportable.
    var isComplete: Bool { coWorkCents != nil && duoCents != nil }
}

/// A ledger income transaction dated on its budget day.
public struct IncomeDailyRecordedIncomeEvent: Equatable {
    public let budgetDay: String
    public let amountCents: Int64

    public init(budgetDay: String, amountCents: Int64) {
        self.budgetDay = budgetDay
        self.amountCents = amountCents
    }
}

public enum IncomeDailyBudgetStatus: Equatable {
    case ready
    case pending
}

/// The rule parameters that changed over time. A nil start day applies the
/// newest rule to every budget day, which is what a fresh install gets.
public struct IncomeDailyBudgetRules: Equatable {
    public let fixedDailyReserveCents: Int64
    public let fixedDailyReserveStartDay: String?
    public let netIncomeDepositStartDay: String?
    public let negativeNetIncomeSplitStartDay: String?

    public init(
        fixedDailyReserveCents: Int64,
        fixedDailyReserveStartDay: String?,
        netIncomeDepositStartDay: String?,
        negativeNetIncomeSplitStartDay: String?
    ) {
        self.fixedDailyReserveCents = fixedDailyReserveCents
        self.fixedDailyReserveStartDay = fixedDailyReserveStartDay
        self.netIncomeDepositStartDay = netIncomeDepositStartDay
        self.negativeNetIncomeSplitStartDay = negativeNetIncomeSplitStartDay
    }

    /// The rules set in BudgetConfiguration.swift.
    public static var configured: IncomeDailyBudgetRules {
        IncomeDailyBudgetRules(
            fixedDailyReserveCents: BudgetConfiguration.fixedDailyReserveCents,
            fixedDailyReserveStartDay: BudgetConfiguration.fixedDailyReserveStartDay,
            netIncomeDepositStartDay: BudgetConfiguration.netIncomeDepositStartDay,
            negativeNetIncomeSplitStartDay: BudgetConfiguration.negativeNetIncomeSplitStartDay
        )
    }
}

/// All money values are integer cents. `monthlyFixedTargetCents` preserves the
/// source day's frozen target for budget days before the fixed daily reserve.
public struct IncomeDailyBudgetInput: Equatable {
    public let budgetDay: String
    public let sourceDay: String
    public let income: IncomeDailyIncomeSnapshot
    public let eligibleExpenseCents: Int64
    public let monthlyFixedTargetCents: Int64

    public init(
        budgetDay: String,
        sourceDay: String,
        income: IncomeDailyIncomeSnapshot,
        eligibleExpenseCents: Int64,
        monthlyFixedTargetCents: Int64
    ) {
        self.budgetDay = budgetDay
        self.sourceDay = sourceDay
        self.income = income
        self.eligibleExpenseCents = eligibleExpenseCents
        self.monthlyFixedTargetCents = monthlyFixedTargetCents
    }
}

public struct IncomeDailyBudgetDayResult: Equatable {
    public let budgetDay: String
    public let sourceDay: String
    public let incomeStatus: IncomeDailyBudgetStatus
    public let budgetStatus: IncomeDailyBudgetStatus
    /// Net income shown to the user: app proceeds (already refund-adjusted) plus local income.
    public let grossIncomeCents: Int64
    /// Customer refunds reported by Hub for this source day.
    public let refundCents: Int64
    public let dailyFixedTargetCents: Int64
    public let depositCents: Int64?
    public let fixedReserveCents: Int64?
    public let livingBudgetCents: Int64?
    public let eligibleExpenseCents: Int64
    public let todayRemainingCents: Int64?
    public let bufferThroughYesterdayCents: Int64?
    /// Live balance includes today's active reserve and overspending, but does
    /// not count living money that has not yet remained unspent at day close.
    public let bufferIncludingTodayCents: Int64?
    /// Projected balance after today's unused living allowance is settled.
    public let bufferAtDayCloseCents: Int64?
    public let todayUnspentLivingCents: Int64?
    public let todayOverspendCents: Int64?
    public let availableBufferBeforeOverspendCents: Int64?
    public let uncoveredOverspendCents: Int64?
    /// The rule flags picked for this budget day when it was calculated.
    public let usesNetIncomeForDeposit: Bool
    public let splitsNegativeNetIncome: Bool
}

public struct IncomeDailyBudgetResult: Equatable {
    public let switchBudgetDay: String
    public let throughBudgetDay: String
    public let days: [IncomeDailyBudgetDayResult]

    /// Inputs are validated to cover at least one day, so `today` is present.
    public var today: IncomeDailyBudgetDayResult { days[days.count - 1] }

    /// Today's balance first covers any negative cumulative balance from earlier days.
    public var todaySavedLivingCents: Int64? {
        guard let remaining = today.todayRemainingCents,
              let cumulative = savedLivingThroughTodayCents else { return nil }
        return min(remaining, cumulative)
    }

    /// Adds each day's signed living balance, including overspending carried forward.
    public var savedLivingThroughTodayCents: Int64? {
        var saved: Int64 = 0
        for day in days {
            guard let remaining = day.todayRemainingCents else { return nil }
            let (next, overflow) = saved.addingReportingOverflow(remaining)
            guard !overflow else { return nil }
            saved = next
        }
        return saved
    }
}

struct IncomeBudgetExpenseTotals {
    private(set) var livingCentsByDay: [String: Int64] = [:]
    private(set) var totalSpentCents: Int64 = 0
    private(set) var fixedPaidFromReserveByMonth: [String: Int64] = [:]
    private(set) var otherSpentByDay: [String: Int64] = [:]

    mutating func recordExpense(
        cents: Int64,
        budgetDay: String,
        recordedDay: String?,
        isFixed: Bool,
        excludedFromLiving: Bool,
        rules: IncomeDailyBudgetRules = .configured
    ) throws {
        let operation = "adding actual expenses"
        totalSpentCents = try IncomeDailyBudgetCalculator.checkedAdd(totalSpentCents, cents, operation: operation)

        if !excludedFromLiving && !Self.excludesFromLiving(isFixed: isFixed, recordedDay: recordedDay, rules: rules) {
            livingCentsByDay[budgetDay] = try IncomeDailyBudgetCalculator.checkedAdd(
                livingCentsByDay[budgetDay, default: 0], cents, operation: operation
            )
        } else if isFixed {
            let month = String(budgetDay.prefix(7))
            fixedPaidFromReserveByMonth[month] = try IncomeDailyBudgetCalculator.checkedAdd(
                fixedPaidFromReserveByMonth[month, default: 0], cents, operation: operation
            )
        } else {
            otherSpentByDay[budgetDay] = try IncomeDailyBudgetCalculator.checkedAdd(
                otherSpentByDay[budgetDay, default: 0], cents, operation: operation
            )
        }
    }

    static func excludesFromLiving(
        isFixed: Bool,
        recordedDay: String?,
        rules: IncomeDailyBudgetRules = .configured
    ) -> Bool {
        guard isFixed, let recordedDay else { return false }
        return IncomeDailyBudgetCalculator.usesFixedDailyReserve(on: recordedDay, rules: rules)
    }
}

struct IncomeBudgetReconciliation {
    let incomeCents: Int64
    let spentCents: Int64
    let remainingCents: Int64
    let depositCents: Int64
    let fixedBalanceCents: Int64
    /// Fixed bills charged to the reserve, before any month-end transfer.
    let fixedPaidCents: Int64
    /// Month-end transfers from the deposit balance that cover closed months' fixed shortfalls.
    let monthCloseTransferCents: Int64
    let currentMonthFixedReserveCents: Int64
    let currentMonthFixedBalanceCents: Int64
    let savedCents: Int64
    let todaySavedCents: Int64
}

public enum IncomeDailyBudgetCalculatorError: Error, Equatable, LocalizedError {
    case invalidDay(String)
    case invalidDateRange
    case inputOutsideRange(String)
    case duplicateBudgetDay(String)
    case missingBudgetDay(String)
    case sourceDayMismatch(budgetDay: String, supplied: String, expected: String)
    case negativeOpeningBuffer(Int64)
    case negativeRecordedIncome(day: String, cents: Int64)
    case negativeRefund(day: String, cents: Int64)
    case negativeEligibleExpense(day: String, cents: Int64)
    case negativeFixedTarget(day: String, cents: Int64)
    case invalidCalendarMonth(String)
    case arithmeticOverflow(String)

    public var errorDescription: String? {
        switch self {
        case .invalidDay(let day):
            return "Invalid Beijing day key: \(day)."
        case .invalidDateRange:
            return "The income budget date range is invalid."
        case .inputOutsideRange(let day):
            return "Budget day \(day) is outside the requested replay range."
        case .duplicateBudgetDay(let day):
            return "More than one income budget input was supplied for \(day)."
        case .missingBudgetDay(let day):
            return "Income budget input is missing for \(day); it cannot be treated as zero."
        case .sourceDayMismatch(let budgetDay, let supplied, let expected):
            return "Budget day \(budgetDay) must use source day \(expected), not \(supplied)."
        case .negativeOpeningBuffer(let cents):
            return "Opening buffer must be non-negative; received \(cents) cents."
        case .negativeRecordedIncome(let day, let cents):
            return "Recorded income for \(day) must be non-negative; received \(cents) cents."
        case .negativeRefund(let day, let cents):
            return "App Store refunds for \(day) must be non-negative; received \(cents) cents."
        case .negativeEligibleExpense(let day, let cents):
            return "Eligible expense for \(day) must be non-negative; received \(cents) cents."
        case .negativeFixedTarget(let day, let cents):
            return "Fixed target for \(day) must be non-negative; received \(cents) cents."
        case .invalidCalendarMonth(let day):
            return "The calendar could not determine the budget month for \(day)."
        case .arithmeticOverflow(let operation):
            return "Income budget arithmetic overflowed while \(operation)."
        }
    }
}

/// Replays daily income allocations from a migration opening balance. A budget
/// day uses the actual income source day two Beijing calendar days earlier; the
/// intervening day is the evening settlement day. Callers should pass every day
/// in the range, including days without a published report.
public enum IncomeDailyBudgetCalculator {
    static func reconcile(_ result: IncomeDailyBudgetResult, expenses: IncomeBudgetExpenseTotals) throws -> IncomeBudgetReconciliation? {
        var income: Int64 = 0
        var deposits: Int64 = 0
        var fixedReserves: Int64 = 0
        var fixedReservesByMonth: [String: Int64] = [:]
        var currentMonthReserves: Int64 = 0
        let currentMonth = String(result.throughBudgetDay.prefix(7))
        let operation = "reconciling cumulative income and spending"

        for day in result.days {
            guard let deposit = day.depositCents, let reserve = day.fixedReserveCents else { return nil }
            income = try checkedAdd(income, day.grossIncomeCents, operation: operation)
            deposits = try checkedAdd(deposits, deposit, operation: operation)
            fixedReserves = try checkedAdd(fixedReserves, reserve, operation: operation)
            let month = String(day.budgetDay.prefix(7))
            fixedReservesByMonth[month] = try checkedAdd(
                fixedReservesByMonth[month, default: 0], reserve, operation: operation
            )
            if day.budgetDay.hasPrefix(currentMonth) {
                currentMonthReserves = try checkedAdd(currentMonthReserves, reserve, operation: operation)
            }
        }
        guard let livingSaved = result.savedLivingThroughTodayCents, let todayRemaining = result.today.todayRemainingCents else {
            return nil
        }
        let fixedPaid = try expenses.fixedPaidFromReserveByMonth.values.reduce(0) {
            try checkedAdd($0, $1, operation: operation)
        }
        let otherSpent = try expenses.otherSpentByDay.values.reduce(0) {
            try checkedAdd($0, $1, operation: operation)
        }
        let saved = try checkedSubtract(livingSaved, otherSpent, operation: operation)
        let todaySaved = try checkedSubtract(
            todayRemaining, expenses.otherSpentByDay[result.throughBudgetDay, default: 0], operation: operation
        )
        // A month closes once its last budget day has passed. Its fixed shortfall is covered
        // from the deposit balance, limited by what the deposit holds, so the next month
        // starts with only its own funding. Backdated bills only enlarge the recomputed transfer.
        var monthCloseTransfers: Int64 = 0
        var depositBalance = deposits
        let closedMonths = Set(fixedReservesByMonth.keys)
            .union(expenses.fixedPaidFromReserveByMonth.keys)
            .filter { $0 < currentMonth }
            .sorted()
        for month in closedMonths {
            let shortfall = try checkedSubtract(
                expenses.fixedPaidFromReserveByMonth[month, default: 0],
                fixedReservesByMonth[month, default: 0],
                operation: operation
            )
            guard shortfall > 0, depositBalance > 0 else { continue }
            let transfer = min(shortfall, depositBalance)
            monthCloseTransfers = try checkedAdd(monthCloseTransfers, transfer, operation: operation)
            depositBalance = try checkedSubtract(depositBalance, transfer, operation: operation)
        }
        let fundedReserves = try checkedAdd(fixedReserves, monthCloseTransfers, operation: operation)
        return try IncomeBudgetReconciliation(
            incomeCents: income,
            spentCents: expenses.totalSpentCents,
            remainingCents: checkedSubtract(income, expenses.totalSpentCents, operation: operation),
            depositCents: depositBalance,
            fixedBalanceCents: checkedSubtract(fundedReserves, fixedPaid, operation: operation),
            fixedPaidCents: fixedPaid,
            monthCloseTransferCents: monthCloseTransfers,
            currentMonthFixedReserveCents: currentMonthReserves,
            currentMonthFixedBalanceCents: checkedSubtract(
                currentMonthReserves, expenses.fixedPaidFromReserveByMonth[currentMonth, default: 0], operation: operation
            ),
            savedCents: saved,
            todaySavedCents: min(todaySaved, saved)
        )
    }

    /// A nil start day also covers the days before the rule was introduced.
    private static func applies(from startDay: String?, on budgetDay: String) -> Bool {
        guard let startDay else { return true }
        return budgetDay >= startDay
    }

    static func usesNetIncomeForDeposit(
        on budgetDay: String,
        rules: IncomeDailyBudgetRules = .configured
    ) -> Bool {
        applies(from: rules.netIncomeDepositStartDay, on: budgetDay)
    }

    static func splitsNegativeNetIncome(
        on budgetDay: String,
        rules: IncomeDailyBudgetRules = .configured
    ) -> Bool {
        applies(from: rules.negativeNetIncomeSplitStartDay, on: budgetDay)
    }

    static func usesFixedDailyReserve(
        on budgetDay: String,
        rules: IncomeDailyBudgetRules = .configured
    ) -> Bool {
        applies(from: rules.fixedDailyReserveStartDay, on: budgetDay)
    }

    /// The fixed costs targeted for the month of `budgetDay` under the daily reserve, or
    /// nil for a day that still follows the monthly target.
    static func fixedMonthlyTargetCents(
        on budgetDay: String,
        calendar: Calendar,
        rules: IncomeDailyBudgetRules = .configured
    ) throws -> Int64? {
        guard usesFixedDailyReserve(on: budgetDay, rules: rules) else { return nil }
        guard rules.fixedDailyReserveCents >= 0 else {
            throw IncomeDailyBudgetCalculatorError.negativeFixedTarget(day: budgetDay, cents: rules.fixedDailyReserveCents)
        }
        guard let date = date(for: budgetDay, calendar: calendar),
              let days = calendar.range(of: .day, in: .month, for: date) else {
            throw IncomeDailyBudgetCalculatorError.invalidCalendarMonth(budgetDay)
        }
        let (target, overflow) = rules.fixedDailyReserveCents.multipliedReportingOverflow(by: Int64(days.count))
        guard !overflow else {
            throw IncomeDailyBudgetCalculatorError.arithmeticOverflow("sizing the monthly fixed target")
        }
        return target
    }

    /// Aggregates ledger income by its own budget date, then assigns that amount
    /// to the same budget day's actual Hub source period (two Beijing days earlier).
    /// Rebuilding this map from current transactions makes edits and deletions idempotent.
    public static func recordedIncomeBySourceDay(
        events: [IncomeDailyRecordedIncomeEvent],
        fromBudgetDay: String,
        throughBudgetDay: String,
        calendar: Calendar
    ) throws -> [String: Int64] {
        guard let firstDate = date(for: fromBudgetDay, calendar: calendar) else {
            throw IncomeDailyBudgetCalculatorError.invalidDay(fromBudgetDay)
        }
        guard let lastDate = date(for: throughBudgetDay, calendar: calendar) else {
            throw IncomeDailyBudgetCalculatorError.invalidDay(throughBudgetDay)
        }
        guard firstDate <= lastDate else {
            throw IncomeDailyBudgetCalculatorError.invalidDateRange
        }

        var totals: [String: Int64] = [:]
        for event in events {
            guard let budgetDate = date(for: event.budgetDay, calendar: calendar) else {
                throw IncomeDailyBudgetCalculatorError.invalidDay(event.budgetDay)
            }
            guard event.amountCents >= 0 else {
                throw IncomeDailyBudgetCalculatorError.negativeRecordedIncome(
                    day: event.budgetDay,
                    cents: event.amountCents
                )
            }
            guard budgetDate >= firstDate, budgetDate <= lastDate else { continue }
            guard let sourceDate = calendar.date(byAdding: .day, value: -2, to: budgetDate) else {
                throw IncomeDailyBudgetCalculatorError.invalidDateRange
            }
            let sourceDay = dayKey(sourceDate, calendar: calendar)
            totals[sourceDay] = try checkedAdd(
                totals[sourceDay, default: 0],
                event.amountCents,
                operation: "adding local income for a source day"
            )
        }
        return totals
    }

    public static func calculate(
        inputs: [IncomeDailyBudgetInput],
        switchBudgetDay: String,
        openingBufferCents: Int64,
        openingFixedFundingCents: Int64?,
        throughBudgetDay: String,
        calendar: Calendar,
        rules: IncomeDailyBudgetRules = .configured
    ) throws -> IncomeDailyBudgetResult {
        guard openingBufferCents >= 0 else {
            throw IncomeDailyBudgetCalculatorError.negativeOpeningBuffer(openingBufferCents)
        }
        guard rules.fixedDailyReserveCents >= 0 else {
            throw IncomeDailyBudgetCalculatorError.negativeFixedTarget(day: switchBudgetDay, cents: rules.fixedDailyReserveCents)
        }
        for startDay in [rules.fixedDailyReserveStartDay, rules.netIncomeDepositStartDay, rules.negativeNetIncomeSplitStartDay].compactMap({ $0 }) {
            guard date(for: startDay, calendar: calendar) != nil else {
                throw IncomeDailyBudgetCalculatorError.invalidDay(startDay)
            }
        }
        guard let firstDate = date(for: switchBudgetDay, calendar: calendar) else {
            throw IncomeDailyBudgetCalculatorError.invalidDay(switchBudgetDay)
        }
        guard let lastDate = date(for: throughBudgetDay, calendar: calendar) else {
            throw IncomeDailyBudgetCalculatorError.invalidDay(throughBudgetDay)
        }
        guard firstDate <= lastDate else {
            throw IncomeDailyBudgetCalculatorError.invalidDateRange
        }
        if let openingFixedFundingCents, openingFixedFundingCents < 0 {
            throw IncomeDailyBudgetCalculatorError.negativeFixedTarget(
                day: switchBudgetDay,
                cents: openingFixedFundingCents
            )
        }

        var inputByDay: [String: IncomeDailyBudgetInput] = [:]
        for input in inputs {
            guard let budgetDate = date(for: input.budgetDay, calendar: calendar) else {
                throw IncomeDailyBudgetCalculatorError.invalidDay(input.budgetDay)
            }
            guard input.budgetDay >= switchBudgetDay, input.budgetDay <= throughBudgetDay else {
                throw IncomeDailyBudgetCalculatorError.inputOutsideRange(input.budgetDay)
            }
            guard let sourceDate = date(for: input.sourceDay, calendar: calendar) else {
                throw IncomeDailyBudgetCalculatorError.invalidDay(input.sourceDay)
            }
            guard let expectedSourceDate = calendar.date(byAdding: .day, value: -2, to: budgetDate) else {
                throw IncomeDailyBudgetCalculatorError.invalidDateRange
            }
            let expectedSourceDay = dayKey(expectedSourceDate, calendar: calendar)
            guard input.sourceDay == expectedSourceDay else {
                throw IncomeDailyBudgetCalculatorError.sourceDayMismatch(
                    budgetDay: input.budgetDay,
                    supplied: input.sourceDay,
                    expected: expectedSourceDay
                )
            }
            guard sourceDate < budgetDate else {
                throw IncomeDailyBudgetCalculatorError.sourceDayMismatch(
                    budgetDay: input.budgetDay,
                    supplied: input.sourceDay,
                    expected: expectedSourceDay
                )
            }
            guard input.eligibleExpenseCents >= 0 else {
                throw IncomeDailyBudgetCalculatorError.negativeEligibleExpense(day: input.budgetDay, cents: input.eligibleExpenseCents)
            }
            guard input.monthlyFixedTargetCents >= 0 else {
                throw IncomeDailyBudgetCalculatorError.negativeFixedTarget(day: input.sourceDay, cents: input.monthlyFixedTargetCents)
            }
            guard input.income.recordedIncomeCents >= 0 else {
                throw IncomeDailyBudgetCalculatorError.negativeRecordedIncome(
                    day: input.budgetDay,
                    cents: input.income.recordedIncomeCents
                )
            }
            guard input.income.refundCents >= 0 else {
                throw IncomeDailyBudgetCalculatorError.negativeRefund(
                    day: input.budgetDay,
                    cents: input.income.refundCents
                )
            }
            guard inputByDay[input.budgetDay] == nil else {
                throw IncomeDailyBudgetCalculatorError.duplicateBudgetDay(input.budgetDay)
            }
            inputByDay[input.budgetDay] = input
        }

        var expectedDates: [Date] = []
        var cursor = firstDate
        while cursor <= lastDate {
            expectedDates.append(cursor)
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else {
                throw IncomeDailyBudgetCalculatorError.invalidDateRange
            }
            cursor = next
        }

        let expectedKeys = expectedDates.map { dayKey($0, calendar: calendar) }
        for key in expectedKeys where inputByDay[key] == nil {
            throw IncomeDailyBudgetCalculatorError.missingBudgetDay(key)
        }

        let switchBudgetMonth = String(switchBudgetDay.prefix(7))
        var fixedFundedByBudgetMonth: [String: Int64] = [:]
        if let openingFixedFundingCents {
            fixedFundedByBudgetMonth[switchBudgetMonth] = openingFixedFundingCents
        }

        var bufferBalance: Int64? = openingBufferCents
        var results: [IncomeDailyBudgetDayResult] = []
        results.reserveCapacity(expectedKeys.count)

        for budgetDay in expectedKeys {
            let input = inputByDay[budgetDay]!
            let budgetDate = date(for: budgetDay, calendar: calendar)!
            let budgetMonth = String(budgetDay.prefix(7))
            if budgetMonth != switchBudgetMonth && fixedFundedByBudgetMonth[budgetMonth] == nil {
                fixedFundedByBudgetMonth[budgetMonth] = 0
            }
            let hasFixedDailyReserve = usesFixedDailyReserve(on: budgetDay, rules: rules)
            let fixedDayTarget = hasFixedDailyReserve ? rules.fixedDailyReserveCents : try dailyFixedTarget(
                monthlyTarget: input.monthlyFixedTargetCents,
                budgetDate: budgetDate,
                budgetDay: budgetDay,
                calendar: calendar
            )
            let bufferThroughYesterday = bufferBalance

            let appIncome = try checkedAdd(
                input.income.coWorkCents ?? 0,
                input.income.duoCents ?? 0,
                operation: "adding the available app incomes"
            )
            let grossIncome = try checkedAdd(
                appIncome,
                input.income.recordedIncomeCents,
                operation: "adding local recorded income"
            )
            let depositsFromNetIncome = usesNetIncomeForDeposit(on: budgetDay, rules: rules)
            let splitsNegativeIncome = splitsNegativeNetIncome(on: budgetDay, rules: rules)
            let depositBase = depositsFromNetIncome
                ? grossIncome
                : try checkedAdd(
                    grossIncome,
                    input.income.refundCents,
                    operation: "replaying the legacy deposit calculation"
                )
            // Hub proceeds already include the developer's share of any refund.
            // A signed split lets the deposit balance absorb half even when net income is negative.
            let deposit = splitsNegativeIncome
                ? depositBase / 2
                : max(0, depositBase) / 2
            let afterDeposit = try checkedSubtract(
                grossIncome,
                deposit,
                operation: "subtracting deposit allocation from net income"
            )
            let fixedReserve: Int64?
            let livingBudget: Int64?
            let budgetStatus: IncomeDailyBudgetStatus

            if hasFixedDailyReserve || fixedDayTarget == 0 {
                fixedReserve = fixedDayTarget
            } else if let alreadyFunded = fixedFundedByBudgetMonth[budgetMonth] {
                let targetRemainder = input.monthlyFixedTargetCents > alreadyFunded
                    ? input.monthlyFixedTargetCents - alreadyFunded
                    : 0
                fixedReserve = min(fixedDayTarget, targetRemainder)
            } else {
                fixedReserve = nil
            }

            if let fixedReserve {
                livingBudget = try checkedSubtract(
                    afterDeposit,
                    fixedReserve,
                    operation: "allocating the remaining amount to living expenses"
                )
                budgetStatus = .ready
            } else {
                livingBudget = nil
                budgetStatus = .pending
            }

            if let alreadyFunded = fixedFundedByBudgetMonth[budgetMonth], let fixedReserve {
                fixedFundedByBudgetMonth[budgetMonth] = try checkedAdd(
                    alreadyFunded,
                    fixedReserve,
                    operation: "adding fixed funding for the budget month"
                )
            }

            let todayRemaining: Int64?
            let todayUnspent: Int64?
            let todayOverspend: Int64?
            let bufferBeforeOverspend: Int64?
            let bufferIncludingToday: Int64?
            let uncoveredOverspend: Int64?
            let bufferAtDayClose: Int64?
            if let livingBudget {
                let remaining = try checkedSubtract(livingBudget, input.eligibleExpenseCents, operation: "subtracting today's eligible expenses")
                todayRemaining = remaining
                todayUnspent = max(0, remaining)
                todayOverspend = remaining < 0 ? -remaining : 0

                if let openingBuffer = bufferBalance {
                    let available = openingBuffer
                    bufferBeforeOverspend = available
                    let overspend = todayOverspend!
                    let liveBalance = available > overspend ? available - overspend : 0
                    let uncovered = overspend > available ? overspend - available : 0
                    bufferIncludingToday = liveBalance
                    uncoveredOverspend = uncovered
                    let closeBalance = try checkedAdd(
                        liveBalance,
                        todayUnspent!,
                        operation: "adding today's unspent living allowance at day close"
                    )
                    bufferAtDayClose = closeBalance
                    bufferBalance = closeBalance
                } else {
                    bufferBeforeOverspend = nil
                    bufferIncludingToday = nil
                    uncoveredOverspend = nil
                    bufferAtDayClose = nil
                }
            } else {
                todayRemaining = nil
                todayUnspent = nil
                todayOverspend = nil
                bufferBeforeOverspend = nil
                bufferIncludingToday = nil
                uncoveredOverspend = nil
                bufferAtDayClose = nil
                bufferBalance = nil
            }

            results.append(IncomeDailyBudgetDayResult(
                budgetDay: budgetDay,
                sourceDay: input.sourceDay,
                incomeStatus: input.income.isComplete ? .ready : .pending,
                budgetStatus: budgetStatus,
                grossIncomeCents: grossIncome,
                refundCents: input.income.refundCents,
                dailyFixedTargetCents: fixedDayTarget,
                depositCents: deposit,
                fixedReserveCents: fixedReserve,
                livingBudgetCents: livingBudget,
                eligibleExpenseCents: input.eligibleExpenseCents,
                todayRemainingCents: todayRemaining,
                bufferThroughYesterdayCents: bufferThroughYesterday,
                bufferIncludingTodayCents: bufferIncludingToday,
                bufferAtDayCloseCents: bufferAtDayClose,
                todayUnspentLivingCents: todayUnspent,
                todayOverspendCents: todayOverspend,
                availableBufferBeforeOverspendCents: bufferBeforeOverspend,
                uncoveredOverspendCents: uncoveredOverspend,
                usesNetIncomeForDeposit: depositsFromNetIncome,
                splitsNegativeNetIncome: splitsNegativeIncome
            ))

        }

        return IncomeDailyBudgetResult(
            switchBudgetDay: switchBudgetDay,
            throughBudgetDay: throughBudgetDay,
            days: results
        )
    }

    private static func dailyFixedTarget(
        monthlyTarget: Int64,
        budgetDate: Date,
        budgetDay: String,
        calendar: Calendar
    ) throws -> Int64 {
        guard let days = calendar.range(of: .day, in: .month, for: budgetDate),
              let dayCount = Int64(exactly: days.count),
              let dayOfMonth = Int64(exactly: calendar.component(.day, from: budgetDate)),
              dayCount > 0 else {
            throw IncomeDailyBudgetCalculatorError.invalidCalendarMonth(budgetDay)
        }
        let base = monthlyTarget / dayCount
        let remainder = monthlyTarget % dayCount
        return try checkedAdd(base, dayOfMonth <= remainder ? 1 : 0, operation: "distributing the monthly fixed target")
    }

    private static func date(for key: String, calendar: Calendar) -> Date? {
        let pieces = key.split(separator: "-", omittingEmptySubsequences: false)
        guard key.count == 10,
              pieces.count == 3,
              pieces[0].count == 4,
              pieces[1].count == 2,
              pieces[2].count == 2,
              pieces.allSatisfy({ $0.utf8.allSatisfy { $0 >= 48 && $0 <= 57 } }),
              let year = Int(pieces[0]),
              let month = Int(pieces[1]),
              let day = Int(pieces[2]) else { return nil }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        guard let value = calendar.date(from: components), dayKey(value, calendar: calendar) == key else { return nil }
        return value
    }

    private static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }

    fileprivate static func checkedAdd(_ lhs: Int64, _ rhs: Int64, operation: String) throws -> Int64 {
        let value = lhs.addingReportingOverflow(rhs)
        guard !value.overflow else {
            throw IncomeDailyBudgetCalculatorError.arithmeticOverflow(operation)
        }
        return value.partialValue
    }

    private static func checkedSubtract(_ lhs: Int64, _ rhs: Int64, operation: String) throws -> Int64 {
        let value = lhs.subtractingReportingOverflow(rhs)
        guard !value.overflow else {
            throw IncomeDailyBudgetCalculatorError.arithmeticOverflow(operation)
        }
        return value.partialValue
    }
}
