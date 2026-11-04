import Foundation

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
func date(_ key: String) -> Date {
    let values = key.split(separator: "-").map { Int($0)! }
    return calendar.date(from: DateComponents(year: values[0], month: values[1], day: values[2], hour: 20))!
}
func expense(_ day: String, _ cents: Int64, category: String = "三餐") -> DailyAllowanceEvent {
    DailyAllowanceEvent(date: date(day), category: category, amountCents: cents, kind: .expense)
}
func calculate(_ state: inout DailySavingsState, _ day: String, _ events: [DailyAllowanceEvent], budget: Int64 = 750_000) throws -> DailySavingsResult {
    try DailySavingsCalculator.calculate(state: &state, monthlyBudgetCents: budget, events: events, now: date(day), calendar: calendar, excludedCategories: ["ai", "住房", "社保"])
}
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fatalError(message) }
}

do {
    var state = DailySavingsState(startDay: "2026-11-01", monthlyBudgetCents: 750_000)
    let first = try calculate(&state, "2026-11-01", [expense("2026-11-01", 10_000)])
    check(first.allowance.todayStartingCents == 20_000, "daily opening is 250")
    check(first.savedIncludingTodayCents == 10_000, "250 less 100 saves 150")
    check(first.savedThroughYesterdayCents == 0, "today is a preview")
    check(first.allowance.tomorrowStartingCents == 20_000, "saved money is not allocated to tomorrow again")
    check(state.closedDayAllowances.isEmpty, "today not closed prematurely")

    let second = try calculate(&state, "2026-11-02", [expense("2026-11-01", 10_000)])
    check(second.savedThroughYesterdayCents == 10_000, "midnight closes previous day once")
    check(second.savedIncludingTodayCents == 30_000, "closed savings plus today's provisional opening")
    let persisted = state
    _ = try calculate(&state, "2026-11-02", [expense("2026-11-01", 10_000)])
    check(state == persisted, "repeated opening is idempotent")

    let revised = try calculate(&state, "2026-11-02", [expense("2026-11-01", 20_000)])
    check(revised.savedThroughYesterdayCents == 0, "backdated expense reduces saved amount")
    check(state.closedDayAllowances["2026-11-01"] == 20_000, "backdate does not rewrite old opening")
    let overdraft = try calculate(&state, "2026-11-02", [expense("2026-11-01", 60_000), expense("2026-11-02", 1)])
    check(overdraft.savedIncludingTodayCents == 0, "savings floor is zero")
    check(overdraft.shortfallCents > 0, "internal shortfall is retained")
    check(overdraft.allowance.todayStartingCents < 20_000, "uncovered overspend compresses future allocation")
    let deleted = try calculate(&state, "2026-11-02", [])
    check(deleted.savedThroughYesterdayCents == 20_000, "deleting backdated expense restores calculated savings")

    var skipped = DailySavingsState(startDay: "2026-11-01", monthlyBudgetCents: 750_000)
    let caughtUp = try calculate(&skipped, "2026-11-10", [])
    check(skipped.closedDayAllowances.count == 9, "missed app opens are caught up")
    check(caughtUp.savedThroughYesterdayCents == 180_000, "catch-up has no double allocation")
    let encoded = try JSONEncoder().encode(skipped)
    var reopened = try JSONDecoder().decode(DailySavingsState.self, from: encoded)
    let reopenedResult = try calculate(&reopened, "2026-11-10", [])
    check(reopenedResult.savedIncludingTodayCents == caughtUp.savedIncludingTodayCents, "restart preserves savings")

    var cross = DailySavingsState(startDay: "2026-11-30", monthlyBudgetCents: 750_000)
    let oldMonthEvents = [expense("2026-11-29", 580_000), expense("2026-11-30", 10_000)]
    let november = try calculate(&cross, "2026-11-30", oldMonthEvents)
    check(november.allowance.todayStartingCents == 20_000, "activation considers earlier month spending")
    check(november.allowance.tomorrowStartingCents == nil, "month end has no same-month forecast")
    let december = try calculate(&cross, "2026-12-01", oldMonthEvents)
    check(december.savedThroughYesterdayCents == 10_000, "month boundary does not reset savings")
    check(december.allowance.todayStartingCents == 750_000 / 31, "new month has its own budget")
    let lateOldMonth = try calculate(&cross, "2026-12-01", [expense("2026-11-29", 580_000), expense("2026-11-30", 40_000)])
    check(lateOldMonth.savedThroughYesterdayCents == 0, "late old-month expense clamps display")
    check(lateOldMonth.allowance.todayStartingCents == 580_000 / 31, "old-month shortfall carries forward")

    // Daily overspending financed from this month's pool must not become next-month debt.
    var financed = DailySavingsState(startDay: "2026-11-01", monthlyBudgetCents: 750_000)
    var financedEvents = [expense("2026-11-01", 30_000)]
    for day in 2...30 {
        let key = String(format: "2026-11-%02d", day)
        let opening = try calculate(&financed, key, financedEvents).allowance.todayStartingCents
        financedEvents.append(expense(key, opening))
    }
    let financedDecember = try calculate(&financed, "2026-12-01", financedEvents)
    check(financedDecember.savedThroughYesterdayCents == 0, "fully spent month has no phantom savings")
    check(financedDecember.allowance.todayStartingCents == 750_000 / 31, "covered daily overrun is not charged to next month twice")
    var huge = DailySavingsState(startDay: "2026-11-01", monthlyBudgetCents: 750_000)
    let hugeEvents = [expense("2026-11-01", 1_500_000)]
    let nextMonth = try calculate(&huge, "2026-12-01", hugeEvents)
    check(nextMonth.allowance.todayStartingCents == 0, "unpaid shortfall uses next month's pool first")
    let followingMonth = try calculate(&huge, "2027-01-01", hugeEvents)
    check(followingMonth.allowance.todayStartingCents == 300_000 / 31, "month funding retires shortfall rather than keeping it forever")

    var policy = DailySavingsState(startDay: "2026-11-01", monthlyBudgetCents: 750_000)
    _ = try calculate(&policy, "2026-11-02", [])
    _ = try calculate(&policy, "2026-11-02", [], budget: 900_000)
    check(policy.closedDayAllowances["2026-11-01"] == 20_000, "budget edit preserves past opening")
    check(policy.budgetChanges["2026-11-02"] == 900_000, "budget edit is effective today")
    var exclusions = DailySavingsState(startDay: "2026-11-01", monthlyBudgetCents: 750_000)
    let filtered = try calculate(&exclusions, "2026-11-01", [expense("2026-11-01", 10_000), expense("2026-11-01", 200_000, category: "住房"), expense("2026-11-20", 100_000)])
    check(filtered.allowance.eligibleExpensesTodayCents == 10_000, "fixed and future expenses do not consume daily allowance")
    print("Daily savings tests passed: midnight, backdate/delete, floor, deficit, catch-up, persistence, month rollover, setting changes and exclusions.")
} catch {
    fatalError("Daily savings test failed: \(error)")
}
