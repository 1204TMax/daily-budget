import Foundation

/// An event that may affect the daily allowance. Expense amounts are positive cents.
public struct DailyAllowanceEvent {
    public enum Kind: Equatable {
        case expense
        case income
        case transfer
    }

    public let date: Date
    public let category: String
    public let amountCents: Int64
    public let kind: Kind

    public init(date: Date, category: String, amountCents: Int64, kind: Kind) {
        self.date = date
        self.category = category
        self.amountCents = amountCents
        self.kind = kind
    }
}

public struct DailyAllowanceResult: Equatable {
    public let todayStartingCents: Int64
    public let todayRemainingCents: Int64
    public let tomorrowStartingCents: Int64?
    public let daysRemainingIncludingToday: Int
    public let daysRemainingStartingTomorrow: Int?
    public let eligibleExpensesBeforeTodayCents: Int64
    public let eligibleExpensesTodayCents: Int64
}

public enum DailyAllowanceCalculatorError: Error, Equatable, LocalizedError {
    case negativeMonthlyBudget(Int64)
    case negativeExpenseAmount(category: String, amountCents: Int64)
    case invalidCalendarMonth
    case arithmeticOverflow(String)

    public var errorDescription: String? {
        switch self {
        case .negativeMonthlyBudget(let amount):
            return "Monthly budget must be non-negative; received \(amount) cents."
        case .negativeExpenseAmount(let category, let amount):
            return "Expense amount for \(category) must be non-negative; received \(amount) cents."
        case .invalidCalendarMonth:
            return "The supplied calendar could not determine this month."
        case .arithmeticOverflow(let operation):
            return "Daily allowance calculation overflowed while \(operation)."
        }
    }
}

/// Calculates a fixed monthly allowance spread across the calendar days remaining in the month.
public enum DailyAllowanceCalculator {
    /// Category names are compared after trimming surrounding whitespace and lowercasing.
    public static let defaultExcludedCategories: Set<String> = [
        "ai",
        "住房",
        "水电煤",
        "话费网费",
        "社保"
    ]

    /// Integer division truncates toward zero to the nearest whole cent. Negative results are
    /// preserved so callers can show an overspend instead of silently clamping it to zero.
    public static func calculate(
        monthlyBudgetCents: Int64,
        events: [DailyAllowanceEvent],
        now: Date,
        calendar: Calendar,
        excludedCategories: Set<String> = DailyAllowanceCalculator.defaultExcludedCategories
    ) throws -> DailyAllowanceResult {
        guard monthlyBudgetCents >= 0 else {
            throw DailyAllowanceCalculatorError.negativeMonthlyBudget(monthlyBudgetCents)
        }

        guard
            let monthInterval = calendar.dateInterval(of: .month, for: now),
            let dayRange = calendar.range(of: .day, in: .month, for: now)
        else {
            throw DailyAllowanceCalculatorError.invalidCalendarMonth
        }

        let todayStart = calendar.startOfDay(for: now)
        let dayOfMonth = calendar.component(.day, from: now)
        let daysRemaining = dayRange.count - dayOfMonth + 1
        guard daysRemaining > 0, let daysRemainingCents = Int64(exactly: daysRemaining) else {
            throw DailyAllowanceCalculatorError.invalidCalendarMonth
        }

        let normalizedExcludedCategories = Set(excludedCategories.map(normalizeCategory))
        var expensesBeforeToday: Int64 = 0
        var expensesToday: Int64 = 0

        for event in events {
            guard event.kind == .expense else { continue }
            guard event.date <= now else { continue }
            guard event.date >= monthInterval.start && event.date < monthInterval.end else { continue }
            guard !normalizedExcludedCategories.contains(normalizeCategory(event.category)) else { continue }
            guard event.amountCents >= 0 else {
                throw DailyAllowanceCalculatorError.negativeExpenseAmount(
                    category: event.category,
                    amountCents: event.amountCents
                )
            }

            if calendar.startOfDay(for: event.date) < todayStart {
                expensesBeforeToday = try checkedAdd(
                    expensesBeforeToday,
                    event.amountCents,
                    operation: "adding expenses before today"
                )
            } else {
                expensesToday = try checkedAdd(
                    expensesToday,
                    event.amountCents,
                    operation: "adding today's expenses"
                )
            }
        }

        let monthlyRemainingBeforeToday = try checkedSubtract(
            monthlyBudgetCents,
            expensesBeforeToday,
            operation: "subtracting expenses before today from the monthly budget"
        )
        let todayStarting = monthlyRemainingBeforeToday / daysRemainingCents
        let todayRemaining = try checkedSubtract(
            todayStarting,
            expensesToday,
            operation: "subtracting today's expenses from today's starting allowance"
        )

        let expensesThroughToday = try checkedAdd(
            expensesBeforeToday,
            expensesToday,
            operation: "adding expenses through today"
        )

        let remainingDaysStartingTomorrow = daysRemaining - 1
        let tomorrowStarting: Int64?
        let tomorrowDays: Int?
        if remainingDaysStartingTomorrow > 0 {
            guard let tomorrowDivisor = Int64(exactly: remainingDaysStartingTomorrow) else {
                throw DailyAllowanceCalculatorError.invalidCalendarMonth
            }
            let monthlyRemainingAfterToday = try checkedSubtract(
                monthlyBudgetCents,
                expensesThroughToday,
                operation: "subtracting expenses through today from the monthly budget"
            )
            tomorrowStarting = monthlyRemainingAfterToday / tomorrowDivisor
            tomorrowDays = remainingDaysStartingTomorrow
        } else {
            tomorrowStarting = nil
            tomorrowDays = nil
        }

        return DailyAllowanceResult(
            todayStartingCents: todayStarting,
            todayRemainingCents: todayRemaining,
            tomorrowStartingCents: tomorrowStarting,
            daysRemainingIncludingToday: daysRemaining,
            daysRemainingStartingTomorrow: tomorrowDays,
            eligibleExpensesBeforeTodayCents: expensesBeforeToday,
            eligibleExpensesTodayCents: expensesToday
        )
    }

    private static func normalizeCategory(_ category: String) -> String {
        category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func checkedAdd(_ lhs: Int64, _ rhs: Int64, operation: String) throws -> Int64 {
        let result = lhs.addingReportingOverflow(rhs)
        guard !result.overflow else {
            throw DailyAllowanceCalculatorError.arithmeticOverflow(operation)
        }
        return result.partialValue
    }

    private static func checkedSubtract(_ lhs: Int64, _ rhs: Int64, operation: String) throws -> Int64 {
        let result = lhs.subtractingReportingOverflow(rhs)
        guard !result.overflow else {
            throw DailyAllowanceCalculatorError.arithmeticOverflow(operation)
        }
        return result.partialValue
    }
}
