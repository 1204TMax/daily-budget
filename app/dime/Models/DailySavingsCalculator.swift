import Foundation

/// Only daily opening allowances are durable. Spending and savings are derived from the ledger,
/// so backdated edits replace the result instead of applying the same adjustment twice.
public struct DailySavingsState: Codable, Equatable {
    public var schemaVersion = 1
    public var startDay: String
    public var budgetChanges: [String: Int64]
    public var closedDayAllowances: [String: Int64]

    public init(startDay: String, monthlyBudgetCents: Int64) {
        self.startDay = startDay
        budgetChanges = [startDay: monthlyBudgetCents]
        closedDayAllowances = [:]
    }
}

public struct DailySavingsResult {
    public let allowance: DailyAllowanceResult
    public let savedThroughYesterdayCents: Int64
    public let savedIncludingTodayCents: Int64
    public let todayUnusedCents: Int64
    public let shortfallCents: Int64
    public let unallocatedMonthCents: Int64
}

public enum DailySavingsError: Error, LocalizedError {
    case invalidState
    case invalidAmount
    case arithmeticOverflow

    public var errorDescription: String? {
        switch self {
        case .invalidState: return "累计预算记录无效，已保留原文件，请先检查。"
        case .invalidAmount: return "账单日期或金额无效，暂时无法计算累计金额。"
        case .arithmeticOverflow: return "预算金额超出可计算范围。"
        }
    }
}

public enum DailySavingsCalculator {
    public static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func calculate(
        state: inout DailySavingsState,
        monthlyBudgetCents: Int64,
        events: [DailyAllowanceEvent],
        now: Date,
        calendar: Calendar,
        excludedCategories: Set<String>
    ) throws -> DailySavingsResult {
        let today = calendar.startOfDay(for: now)
        let todayKey = dayKey(today, calendar: calendar)
        guard monthlyBudgetCents >= 0, state.schemaVersion == 1,
              let start = date(state.startDay, calendar: calendar), start <= today,
              let span = calendar.dateComponents([.day], from: start, to: today).day,
              span <= 36_600, state.budgetChanges[state.startDay] != nil,
              state.budgetChanges.allSatisfy({ date($0.key, calendar: calendar) != nil && $0.key >= state.startDay && $0.value >= 0 }),
              state.closedDayAllowances.allSatisfy({ date($0.key, calendar: calendar) != nil && $0.key >= state.startDay && $0.key < todayKey && $0.value >= 0 }) else {
            throw DailySavingsError.invalidState
        }

        // A new setting changes today's and future allocations, never closed days.
        let latestBudget = state.budgetChanges.filter { $0.key <= todayKey }.max { $0.key < $1.key }?.value
        if latestBudget != monthlyBudgetCents { state.budgetChanges[todayKey] = monthlyBudgetCents }
        let exclusions = Set(excludedCategories.map(normalize))
        var spending: [String: Int64] = [:]
        for event in events where event.kind == .expense && event.date <= now && !exclusions.contains(normalize(event.category)) {
            guard event.amountCents >= 0 else { throw DailySavingsError.invalidAmount }
            let key = dayKey(event.date, calendar: calendar)
            spending[key] = try add(spending[key] ?? 0, event.amountCents)
        }

        let startMonth = String(state.startDay.prefix(7))
        var preStartSpending: Int64 = 0
        for (key, amount) in spending where key < state.startDay && key.hasPrefix(startMonth) {
            preStartSpending = try add(preStartSpending, amount)
        }
        let policies = state.budgetChanges.sorted { $0.key < $1.key }
        var policyIndex = 0
        var budget = policies[0].value
        var balance: Int64 = 0
        var allocatedByMonth: [String: Int64] = [:]
        var cursor = start

        func pool(for key: String, monthlyBudget: Int64) throws -> Int64 {
            let month = String(key.prefix(7))
            let baseline = month == startMonth ? preStartSpending : 0
            let assigned = allocatedByMonth[month] ?? 0
            let deficit = balance < 0 ? try subtract(0, balance) : 0
            return try subtract(subtract(subtract(monthlyBudget, baseline), assigned), deficit)
        }
        func openingAllowance(on day: Date, pool: Int64) throws -> Int64 {
            guard let range = calendar.range(of: .day, in: .month, for: day) else { throw DailySavingsError.invalidState }
            let remaining = range.count - calendar.component(.day, from: day) + 1
            guard remaining > 0 else { throw DailySavingsError.invalidState }
            return max(0, pool / Int64(remaining))
        }

        while cursor < today {
            let key = dayKey(cursor, calendar: calendar)
            while policyIndex + 1 < policies.count && policies[policyIndex + 1].key <= key {
                policyIndex += 1
                budget = policies[policyIndex].value
            }
            let opening: Int64
            if let existing = state.closedDayAllowances[key] {
                opening = existing
            } else {
                opening = try openingAllowance(on: cursor, pool: pool(for: key, monthlyBudget: budget))
                state.closedDayAllowances[key] = opening
            }
            let month = String(key.prefix(7))
            allocatedByMonth[month] = try add(allocatedByMonth[month] ?? 0, opening)
            balance = try subtract(add(balance, opening), spending[key] ?? 0)
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { throw DailySavingsError.invalidState }
            if calendar.component(.month, from: next) != calendar.component(.month, from: cursor) {
                // Settle the old month's unassigned pool exactly once during replay. It has
                // already financed any excess over daily allowances; only a genuine unpaid
                // remainder may reduce next month's budget. This also retires large deficits.
                let baseline = month == startMonth ? preStartSpending : 0
                let unassigned = try subtract(subtract(budget, baseline), allocatedByMonth[month] ?? 0)
                balance = try add(balance, unassigned)
            }
            cursor = next
        }

        let monthPool = try pool(for: todayKey, monthlyBudget: monthlyBudgetCents)
        let opening = try openingAllowance(on: today, pool: monthPool)
        let spentToday = spending[todayKey] ?? 0
        let remaining = try subtract(opening, spentToday)
        let liveBalance = try add(balance, remaining)
        let range = calendar.range(of: .day, in: .month, for: today)!
        let days = range.count - calendar.component(.day, from: today) + 1
        let month = String(todayKey.prefix(7))
        var beforeToday: Int64 = 0
        for (key, amount) in spending where key.hasPrefix(month) && key < todayKey {
            beforeToday = try add(beforeToday, amount)
        }

        let tomorrow: Int64?
        if days > 1 {
            // Simulate today's single close; the same unused money cannot also fund tomorrow.
            let oldDeficit = balance < 0 ? try subtract(0, balance) : 0
            let newDeficit = liveBalance < 0 ? try subtract(0, liveBalance) : 0
            let tomorrowPool = try subtract(add(subtract(monthPool, opening), oldDeficit), newDeficit)
            tomorrow = max(0, tomorrowPool / Int64(days - 1))
        } else { tomorrow = nil }

        return DailySavingsResult(
            allowance: DailyAllowanceResult(
                todayStartingCents: opening,
                todayRemainingCents: remaining,
                tomorrowStartingCents: tomorrow,
                daysRemainingIncludingToday: days,
                daysRemainingStartingTomorrow: days > 1 ? days - 1 : nil,
                eligibleExpensesBeforeTodayCents: beforeToday,
                eligibleExpensesTodayCents: spentToday
            ),
            savedThroughYesterdayCents: max(0, balance),
            savedIncludingTodayCents: max(0, liveBalance),
            todayUnusedCents: max(0, remaining),
            shortfallCents: liveBalance < 0 ? try subtract(0, liveBalance) : 0,
            unallocatedMonthCents: monthPool
        )
    }

    private static func date(_ key: String, calendar: Calendar) -> Date? {
        let pieces = key.split(separator: "-").compactMap { Int($0) }
        guard key.count == 10, pieces.count == 3, let result = calendar.date(from: DateComponents(year: pieces[0], month: pieces[1], day: pieces[2])), dayKey(result, calendar: calendar) == key else { return nil }
        return result
    }

    private static func normalize(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    private static func add(_ lhs: Int64, _ rhs: Int64) throws -> Int64 {
        let result = lhs.addingReportingOverflow(rhs)
        guard !result.overflow else { throw DailySavingsError.arithmeticOverflow }
        return result.partialValue
    }
    private static func subtract(_ lhs: Int64, _ rhs: Int64) throws -> Int64 {
        let result = lhs.subtractingReportingOverflow(rhs)
        guard !result.overflow else { throw DailySavingsError.arithmeticOverflow }
        return result.partialValue
    }
}
