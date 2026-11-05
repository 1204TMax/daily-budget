import Foundation

private enum TestFailure: Error, CustomStringConvertible {
    case assertion(String)

    var description: String {
        switch self {
        case .assertion(let message): return message
        }
    }
}

private let calendar: Calendar = {
    var value = Calendar(identifier: .gregorian)
    value.timeZone = TimeZone(secondsFromGMT: 0)!
    value.locale = Locale(identifier: "en_US_POSIX")
    return value
}()

private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    guard let result = calendar.date(from: components) else {
        fatalError("Could not construct test date \(year)-\(month)-\(day) \(hour):00 UTC")
    }
    return result
}

private func event(
    _ year: Int,
    _ month: Int,
    _ day: Int,
    hour: Int = 9,
    category: String,
    amountCents: Int64,
    kind: DailyAllowanceEvent.Kind = .expense
) -> DailyAllowanceEvent {
    DailyAllowanceEvent(
        date: date(year, month, day, hour),
        category: category,
        amountCents: amountCents,
        kind: kind
    )
}

private func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ label: String) throws {
    guard actual == expected else {
        throw TestFailure.assertion("\(label): expected \(expected), received \(actual)")
    }
}

private func expectThrows(
    _ expected: DailyAllowanceCalculatorError,
    label: String,
    _ operation: () throws -> Void
) throws {
    do {
        try operation()
        throw TestFailure.assertion("\(label): expected error \(expected)")
    } catch let error as DailyAllowanceCalculatorError {
        try expectEqual(error, expected, label)
    }
}

private func runDailyAllowanceTests() throws {
    try testMonthStartAndTodaySpend()
    try testPreviousDayCarryForward()
    try testMonthEndAndNegativeBalance()
    try testLeapYearFebruary()
    try testExcludedCategoriesAndNonExpenseEvents()
    try testFutureEventsAreIgnored()
    try testOverflowIsExplicit()
    print("PASS: 7 daily allowance scenarios")
}

private func testMonthStartAndTodaySpend() throws {
        let result = try DailyAllowanceCalculator.calculate(
            monthlyBudgetCents: 31_000,
            events: [
                event(2025, 2, 28, category: "餐饮", amountCents: 50_000),
                event(2025, 3, 1, category: "餐饮", amountCents: 500)
            ],
            now: date(2025, 3, 1),
            calendar: calendar
        )

        try expectEqual(result.daysRemainingIncludingToday, 31, "March 1 remaining days")
        try expectEqual(result.todayStartingCents, 1_000, "month-start allowance")
        try expectEqual(result.eligibleExpensesTodayCents, 500, "month-start expense")
        try expectEqual(result.todayRemainingCents, 500, "today remaining after spending")
        try expectEqual(result.tomorrowStartingCents, 1_016, "tomorrow allowance after today's spend")
    }

private func testPreviousDayCarryForward() throws {
        let result = try DailyAllowanceCalculator.calculate(
            monthlyBudgetCents: 3_100,
            events: [
                event(2025, 3, 1, category: "餐饮", amountCents: 1_000),
                event(2025, 3, 2, hour: 10, category: "餐饮", amountCents: 200)
            ],
            now: date(2025, 3, 2),
            calendar: calendar
        )

        try expectEqual(result.eligibleExpensesBeforeTodayCents, 1_000, "previous-day carry forward")
        try expectEqual(result.todayStartingCents, 70, "today start after previous-day spending")
        try expectEqual(result.todayRemainingCents, -130, "today negative balance")
        try expectEqual(result.tomorrowStartingCents, 65, "tomorrow start after spending through today")
    }

private func testMonthEndAndNegativeBalance() throws {
        let result = try DailyAllowanceCalculator.calculate(
            monthlyBudgetCents: 1_000,
            events: [
                event(2025, 5, 1, category: "餐饮", amountCents: 1_500),
                event(2025, 5, 31, hour: 10, category: "餐饮", amountCents: 200)
            ],
            now: date(2025, 5, 31),
            calendar: calendar
        )

        try expectEqual(result.daysRemainingIncludingToday, 1, "month-end remaining days")
        try expectEqual(result.todayStartingCents, -500, "month-end overspend at start of day")
        try expectEqual(result.todayRemainingCents, -700, "month-end negative remaining balance")
        try expectEqual(result.tomorrowStartingCents, nil, "no tomorrow allowance after month end")
        try expectEqual(result.daysRemainingStartingTomorrow, nil, "no remaining days after month end")
    }

private func testLeapYearFebruary() throws {
        let result = try DailyAllowanceCalculator.calculate(
            monthlyBudgetCents: 2_900,
            events: [event(2024, 2, 29, category: "餐饮", amountCents: 1_000)],
            now: date(2024, 2, 28),
            calendar: calendar
        )

        try expectEqual(result.daysRemainingIncludingToday, 2, "leap-year February 28 remaining days")
        try expectEqual(result.todayStartingCents, 1_450, "leap-year February 28 allowance")
        try expectEqual(result.eligibleExpensesTodayCents, 0, "future leap day expense ignored")
        try expectEqual(result.tomorrowStartingCents, 2_900, "leap-year February 29 allowance")
    }

private func testExcludedCategoriesAndNonExpenseEvents() throws {
        let events = [
            event(2025, 4, 9, category: " AI ", amountCents: 1_000),
            event(2025, 4, 9, category: "住房", amountCents: 2_000),
            event(2025, 4, 9, category: "水电煤", amountCents: 3_000),
            event(2025, 4, 9, category: "话费网费", amountCents: 4_000),
            event(2025, 4, 9, category: "社保", amountCents: 5_000),
            event(2025, 4, 9, category: "餐饮", amountCents: 1_000),
            event(2025, 4, 9, category: "宠物", amountCents: 700),
            event(2025, 4, 9, category: "餐饮", amountCents: 25_000, kind: .income),
            event(2025, 4, 9, category: "餐饮", amountCents: 25_000, kind: .transfer),
            event(2025, 4, 10, hour: 10, category: "餐饮", amountCents: 500)
        ]

        let defaultResult = try DailyAllowanceCalculator.calculate(
            monthlyBudgetCents: 31_000,
            events: events,
            now: date(2025, 4, 10),
            calendar: calendar
        )
        try expectEqual(defaultResult.eligibleExpensesBeforeTodayCents, 2_700, "AI spending counts alongside other daily spending")
        try expectEqual(defaultResult.eligibleExpensesTodayCents, 500, "income and transfer do not count")

        let customResult = try DailyAllowanceCalculator.calculate(
            monthlyBudgetCents: 31_000,
            events: events,
            now: date(2025, 4, 10),
            calendar: calendar,
            excludedCategories: DailyAllowanceCalculator.defaultExcludedCategories.union(["宠物"])
        )
        try expectEqual(customResult.eligibleExpensesBeforeTodayCents, 2_000, "externally configured excluded category")
    }

private func testFutureEventsAreIgnored() throws {
        let result = try DailyAllowanceCalculator.calculate(
            monthlyBudgetCents: 3_100,
            events: [
                event(2025, 3, 2, hour: 13, category: "餐饮", amountCents: 500),
                event(2025, 3, 3, hour: 9, category: "餐饮", amountCents: 500)
            ],
            now: date(2025, 3, 2, 12),
            calendar: calendar
        )

        try expectEqual(result.todayStartingCents, 103, "future events do not change today's opening amount")
        try expectEqual(result.eligibleExpensesTodayCents, 0, "later-today event ignored")
        try expectEqual(result.tomorrowStartingCents, 106, "future event does not reduce tomorrow's allowance")
    }

private func testOverflowIsExplicit() throws {
        try expectThrows(.arithmeticOverflow("adding expenses through today"), label: "sum overflow") {
            _ = try DailyAllowanceCalculator.calculate(
                monthlyBudgetCents: 0,
                events: [
                    event(2025, 3, 1, category: "餐饮", amountCents: Int64.max),
                    event(2025, 3, 2, category: "餐饮", amountCents: 1)
                ],
                now: date(2025, 3, 2),
                calendar: calendar
            )
        }

        try expectThrows(.negativeMonthlyBudget(-1), label: "negative budget") {
            _ = try DailyAllowanceCalculator.calculate(
                monthlyBudgetCents: -1,
                events: [],
                now: date(2025, 3, 2),
                calendar: calendar
            )
        }
    }

try runDailyAllowanceTests()
