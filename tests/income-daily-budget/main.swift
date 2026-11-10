import Foundation

private var calendar: Calendar = {
    var value = Calendar(identifier: .gregorian)
    value.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    return value
}()

private struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

private func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    guard condition() else { throw TestFailure(description: message) }
}

private func input(
    _ budgetDay: String,
    income: IncomeDailyIncomeSnapshot = .init(coWorkCents: 0, duoCents: 0),
    recordedIncomeCents: Int64? = nil,
    expenses: Int64 = 0,
    fixedTarget: Int64 = 425_000,
    sourceDay: String? = nil
) -> IncomeDailyBudgetInput {
    let source = sourceDay ?? incomeSourceDay(budgetDay)
    return IncomeDailyBudgetInput(
        budgetDay: budgetDay,
        sourceDay: source,
        income: .init(
            coWorkCents: income.coWorkCents,
            duoCents: income.duoCents,
            recordedIncomeCents: recordedIncomeCents ?? income.recordedIncomeCents
        ),
        eligibleExpenseCents: expenses,
        monthlyFixedTargetCents: fixedTarget
    )
}

private func incomeSourceDay(_ day: String) -> String {
    let values = day.split(separator: "-").compactMap { Int($0) }
    precondition(values.count == 3)
    let date = calendar.date(from: DateComponents(year: values[0], month: values[1], day: values[2], hour: 12))!
    return dayKey(calendar.date(byAdding: .day, value: -2, to: date)!)
}

private func dayKey(_ date: Date) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
}

private func calculate(
    _ inputs: [IncomeDailyBudgetInput],
    switchDay: String? = nil,
    through: String? = nil,
    openingBuffer: Int64 = 0,
    openingFixed: Int64? = 0
) throws -> IncomeDailyBudgetResult {
    guard let first = inputs.first, let last = inputs.last else { fatalError("test needs at least one input") }
    return try IncomeDailyBudgetCalculator.calculate(
        inputs: inputs,
        switchBudgetDay: switchDay ?? first.budgetDay,
        openingBufferCents: openingBuffer,
        openingFixedFundingCents: openingFixed,
        throughBudgetDay: through ?? last.budgetDay,
        calendar: calendar
    )
}

private func fillDays(
    from firstDay: String,
    through lastDay: String,
    fixedTarget: Int64 = 425_000,
    overrides: [String: IncomeDailyBudgetInput] = [:]
) -> [IncomeDailyBudgetInput] {
    let first = parseDate(firstDay)
    let last = parseDate(lastDay)
    precondition(first <= last)
    var result: [IncomeDailyBudgetInput] = []
    var cursor = first
    while cursor <= last {
        let key = dayKey(cursor)
        result.append(overrides[key] ?? input(key, fixedTarget: fixedTarget))
        cursor = calendar.date(byAdding: .day, value: 1, to: cursor)!
    }
    return result
}

private func parseDate(_ day: String) -> Date {
    let values = day.split(separator: "-").compactMap { Int($0) }
    precondition(values.count == 3)
    return calendar.date(from: DateComponents(year: values[0], month: values[1], day: values[2], hour: 12))!
}

private func expectThrows(_ operation: () throws -> Void, _ message: String) {
    do {
        try operation()
        fatalError("Expected error: \(message)")
    } catch is IncomeDailyBudgetCalculatorError {
        return
    } catch {
        fatalError("Unexpected error for \(message): \(error)")
    }
}

do {
    try testGrossSplitAndEligibleExpense()
    try testLowIncomeAndZeroIncome()
    try testFixedDailyRemainderAndMonthlyCap()
    try testLiveBufferAndDayCloseSettlement()
    try testVisibleLivingSavingsAndConfirmedFixedFunding()
    try testOverdraftFloorAndUncoveredAmount()
    try testPartialIncomeAndMonthlyFunding()
    try testBackfillAndRepeatedReplay()
    try testMonthBoundaryAndSourceDayMapping()
    try testRecordedIncomeAggregationAndSourceMapping()
    try testRecordedIncomeReplaysWithHubReports()
    try testNegativeLivingBudgetAccumulation()
    try testReserveReclaimConservation()
    try testInvalidOrMissingInput()
    print("PASS: 14 income daily budget scenarios")
} catch {
    fatalError("Income daily budget test failed: \(error)")
}

private func testGrossSplitAndEligibleExpense() throws {
    let result = try calculate([
        input(
            "2026-11-05",
            income: .init(coWorkCents: 30_001, duoCents: 9_999),
            expenses: 5_000,
            fixedTarget: 300_000
        )
    ])
    let today = result.today
    try check(today.sourceDay == "2026-11-03", "budget day must use the actual income source day two days earlier")
    try check(today.grossIncomeCents == 40_000, "sum both published app values")
    try check(today.depositCents == 20_000, "deposit half of gross income before living expenses")
    try check(today.fixedReserveCents == 10_000, "fixed reservation is funded in full up to the daily target")
    try check(today.livingBudgetCents == 10_000, "the remainder after deposit and fixed costs is today's living allowance")
    try check(today.eligibleExpenseCents == 5_000 && today.todayRemainingCents == 5_000, "eligible living expense reduces today's balance exactly once")
    try check(
        today.depositCents! + today.fixedReserveCents! + today.livingBudgetCents! == today.grossIncomeCents,
        "all allocation cents must sum exactly to gross income"
    )

    for cents in 1...201 {
        let penny = try calculate([
            input(
                "2026-11-05",
                income: .init(coWorkCents: Int64(cents), duoCents: 0),
                fixedTarget: 0
            )
        ]).today
        try check(
            penny.depositCents! + penny.fixedReserveCents! + penny.livingBudgetCents! == Int64(cents),
            "odd-cent percentage splits must conserve every cent"
        )
    }
}

private func testLowIncomeAndZeroIncome() throws {
    let exactThreshold = try calculate([
        input("2026-11-05", income: .init(coWorkCents: 10_167, duoCents: 0), fixedTarget: 425_000)
    ]).today
    try check(exactThreshold.dailyFixedTargetCents == 10_167, "30-day target is distributed exactly")
    try check(exactThreshold.depositCents == 5_083, "half of a low income is still saved")
    try check(exactThreshold.fixedReserveCents == 10_167, "fixed costs are always pre-reserved in full")
    try check(exactThreshold.livingBudgetCents == -5_083, "income below the fixed share leaves the living budget negative")

    let zero = try calculate([
        input("2026-11-05", income: .init(coWorkCents: 0, duoCents: 0), fixedTarget: 425_000)
    ], openingBuffer: 2_500).today
    try check(zero.incomeStatus == .ready && zero.budgetStatus == .ready, "a complete zero is not pending")
    try check(zero.grossIncomeCents == 0 && zero.livingBudgetCents == -10_167, "zero income still funds fixed costs and leaves living negative")
    try check(zero.bufferIncludingTodayCents == 0, "the unfunded living share consumes the existing buffer")

    let negative = try calculate([
        input("2026-11-05", income: .init(coWorkCents: -500, duoCents: 0), fixedTarget: 425_000)
    ]).today
    try check(negative.incomeStatus == .ready && negative.grossIncomeCents == -500, "negative published refund is retained in gross income")
    try check(negative.livingBudgetCents == -10_167, "negative gross income allocates from a zero floor and still funds fixed costs")
}

private func testFixedDailyRemainderAndMonthlyCap() throws {
    let remainderDays = try calculate(
        fillDays(from: "2026-11-02", through: "2026-11-12", fixedTarget: 3_100),
        switchDay: "2026-11-02",
        through: "2026-11-12"
    )
    try check(remainderDays.days[0].dailyFixedTargetCents == 104, "first of 10 remainder days receives an extra cent")
    try check(remainderDays.days[10].dailyFixedTargetCents == 103, "the next budget month day uses the base quotient")

    let raisedAndCapped = try calculate([
        input("2026-11-02", income: .init(coWorkCents: 30_000, duoCents: 0), fixedTarget: 3_100),
        input("2026-11-03", income: .init(coWorkCents: 30_000, duoCents: 0), fixedTarget: 3_100)
    ], switchDay: "2026-11-02", through: "2026-11-03", openingFixed: 3_095)
    try check(raisedAndCapped.days[0].fixedReserveCents == 5, "legacy opening leaves only five cents under the monthly cap")
    try check(raisedAndCapped.days[1].fixedReserveCents == 0, "the next day respects the reached monthly cap")

    let fullMonth = try calculate(
        fillDays(
            from: "2026-11-01",
            through: "2026-11-30",
            fixedTarget: 425_000,
            overrides: Dictionary(uniqueKeysWithValues: (1...30).map { day in
                let key = String(format: "2026-11-%02d", day)
                return (key, input(key, income: .init(coWorkCents: 1_000_000, duoCents: 0), fixedTarget: 425_000))
            })
        ),
        switchDay: "2026-11-01",
        through: "2026-11-30",
        openingFixed: 0
    )
    let monthlyFixed = fullMonth.days.compactMap(\.fixedReserveCents).reduce(0, +)
    try check(monthlyFixed == 425_000, "a fully funded month stops exactly at the fixed target")
}

private func testLiveBufferAndDayCloseSettlement() throws {
    let result = try calculate([
        input(
            "2026-11-05",
            income: .init(coWorkCents: 10_000, duoCents: 0),
            expenses: 3_000,
            fixedTarget: 0
        )
    ], openingBuffer: 1_000).today
    try check(result.depositCents == 5_000, "deposit is half of gross income")
    try check(result.livingBudgetCents == 5_000 && result.todayRemainingCents == 2_000, "remaining living budget is visible")
    try check(result.bufferThroughYesterdayCents == 1_000, "opening buffer is separate from today's allocation")
    try check(result.bufferIncludingTodayCents == 1_000, "live buffer equals the opening buffer without unspent living money")
    try check(result.bufferAtDayCloseCents == 3_000, "day close adds today's unused living amount once")
}

private func testVisibleLivingSavingsAndConfirmedFixedFunding() throws {
    let november5 = input("2026-11-05", income: .init(coWorkCents: 125_000, duoCents: 25_000), expenses: 4_200)
    let firstDay = try calculate([november5], openingBuffer: 1_000, openingFixed: 40_333)
    try check(firstDay.today.todayRemainingCents == 60_633, "today's signed living balance is the remainder after one expense deduction")
    try check(firstDay.savedLivingThroughTodayCents == 60_633, "the cumulative display includes today's remainder without old balance")
    try check(firstDay.todaySavedLivingCents == 60_633, "without historical debt today's saved amount equals the day's balance")
    try check(firstDay.today.fixedReserveCents == 10_167, "the prior opening funding does not change the daily deduction")
    try check(firstDay.today.fixedReserveCents! + 40_333 == 50_500, "the confirmed fixed funding is counted once")

    let afterMidnight = try calculate([november5, input("2026-11-06")], openingFixed: 40_333)
    try check(afterMidnight.savedLivingThroughTodayCents == 50_466, "midnight carries the signed balances including the new day's fixed deficit")
    try check(afterMidnight.todaySavedLivingCents == -10_167, "a day whose fixed funding exceeds its income shows a negative saved amount")

    let pendingToday = try calculate([november5, input("2026-11-06", income: .init())], openingFixed: 40_333)
    try check(pendingToday.savedLivingThroughTodayCents == 50_466, "a zero-income day adds its fixed funding deficit to the cumulative balance")

    let november6 = input("2026-11-06", income: .init(coWorkCents: 100_000, duoCents: 0), expenses: 100_000)
    let overspentDay = try calculate([november5, november6], openingFixed: 40_333)
    try check(overspentDay.days[1].todayRemainingCents == -60_167, "today's signed living balance keeps the full overspend")
    try check(overspentDay.savedLivingThroughTodayCents == 466, "cumulative savings add the signed daily balance without a zero floor")

    let sameIncomeWithoutSpending = try calculate([
        november5,
        input("2026-11-06", income: .init(coWorkCents: 100_000, duoCents: 0), expenses: 0)
    ], openingFixed: 40_333)
    try check(
        overspentDay.days[1].depositCents == 50_000 && overspentDay.days[1].depositCents == sameIncomeWithoutSpending.days[1].depositCents,
        "living expenses do not change the daily deposit"
    )
    try check(
        overspentDay.days[1].fixedReserveCents == 10_167 && overspentDay.days[1].fixedReserveCents == sameIncomeWithoutSpending.days[1].fixedReserveCents,
        "living expenses do not change the daily fixed allocation"
    )

    let november7 = input("2026-11-07", income: .init(coWorkCents: 100_000, duoCents: 0), expenses: 0)
    let afterPositiveDay = try calculate([november5, november6, november7], openingFixed: 40_333)
    try check(afterPositiveDay.days[2].todayRemainingCents == 39_833, "the following day's positive living balance is available")
    try check(afterPositiveDay.savedLivingThroughTodayCents == 40_299, "the following day's savings offset the carried deficit exactly once")
    try check(afterPositiveDay.todaySavedLivingCents == 39_833, "today's saved display also subtracts the prior negative cumulative balance")

    let backdatedExpense = input("2026-11-06", income: .init(coWorkCents: 100_000), expenses: 110_000)
    let historyRevised = try calculate([november5, backdatedExpense, november7], openingFixed: 40_333)
    try check(historyRevised.todaySavedLivingCents == 30_299 && historyRevised.savedLivingThroughTodayCents == 30_299,
        "a backdated expense changes both today's saved amount and the cumulative balance")

    let heavyOverspend = input("2026-11-06", income: .init(coWorkCents: 100_000), expenses: 200_000)
    let smallPositiveDay = input("2026-11-07", income: .init(coWorkCents: 10_000), fixedTarget: 0)
    let debtRemaining = try calculate([november5, heavyOverspend, smallPositiveDay], openingFixed: 40_333)
    try check(debtRemaining.today.todayRemainingCents == 5_000, "the daily living balance stays separately available")
    try check(debtRemaining.todaySavedLivingCents == -94_534 && debtRemaining.savedLivingThroughTodayCents == -94_534,
        "both saved displays remain negative until the carried deficit is covered")

    let november8 = input("2026-11-08", income: .init(coWorkCents: 100_000), expenses: 0)
    let debtCleared = try calculate([november5, november6, november7, november8], openingFixed: 40_333)
    try check(debtCleared.todaySavedLivingCents == debtCleared.today.todayRemainingCents,
        "after debt is covered it is not subtracted again on subsequent days")
    try check(debtCleared.savedLivingThroughTodayCents == 80_132, "cumulative savings continue from the covered balance")
}

private func testOverdraftFloorAndUncoveredAmount() throws {
    let result = try calculate([
        input(
            "2026-11-05",
            income: .init(coWorkCents: 10_000, duoCents: 0),
            expenses: 6_000,
            fixedTarget: 0
        )
    ], openingBuffer: 500).today
    try check(result.todayRemainingCents == -1_000, "today overage is reported separately from the allowance")
    try check(result.bufferIncludingTodayCents == 0, "overspending consumes the buffer immediately and floors at zero")
    try check(result.uncoveredOverspendCents == 500, "overspending beyond the buffer is visible without a negative balance")
    try check(result.bufferAtDayCloseCents == 0, "an uncovered deficit is not charged again at day close")
}

private func testPartialIncomeAndMonthlyFunding() throws {
    let result = try calculate(
        fillDays(
            from: "2026-11-05",
            through: "2026-12-01",
            fixedTarget: 425_000,
            overrides: [
                "2026-11-05": input("2026-11-05", income: .init(), fixedTarget: 425_000),
                "2026-11-06": input("2026-11-06", income: .init(coWorkCents: 20_000), fixedTarget: 425_000),
                "2026-12-01": input("2026-12-01", income: .init(coWorkCents: 20_000, duoCents: 0), fixedTarget: 310_000)
            ]
        ),
        switchDay: "2026-11-05",
        through: "2026-12-01",
        openingBuffer: 1_000,
        openingFixed: 2_000
    )
    try check(result.days[0].incomeStatus == .pending && result.days[0].grossIncomeCents == 0, "no reports currently contribute zero")
    try check(result.days[0].livingBudgetCents == -10_167 && result.days[0].depositCents == 0, "a zero-income day still funds fixed costs out of living")
    try check(result.days[0].bufferThroughYesterdayCents == 1_000, "known opening is preserved")
    try check(result.days[1].incomeStatus == .pending && result.days[1].grossIncomeCents == 20_000, "one published app is enough to calculate the day's allocation")
    try check(result.days[1].budgetStatus == .ready && result.days[1].fixedReserveCents == 10_167, "a missing day does not block later fixed funding")
    try check(result.days[1].depositCents == 10_000 && result.days[1].bufferIncludingTodayCents == 0, "the reported amount funds the usual allocations")
    try check(result.today.budgetStatus == .ready && result.today.livingBudgetCents == 0, "a new month starts a new fixed fund")
    try check(result.today.bufferIncludingTodayCents == 0, "the running balance remains calculable across months")
}

private func testBackfillAndRepeatedReplay() throws {
    let firstDay = input("2026-11-05", income: .init(coWorkCents: 20_000), expenses: 2_000, fixedTarget: 30_000)
    let secondDay = input("2026-11-06", income: .init(coWorkCents: 20_000, duoCents: 0), expenses: 1_000, fixedTarget: 0)
    let initial = try calculate([firstDay, secondDay], switchDay: "2026-11-05", through: "2026-11-06", openingBuffer: 1_000)
    let repeated = try calculate([firstDay, secondDay], switchDay: "2026-11-05", through: "2026-11-06", openingBuffer: 1_000)
    try check(initial == repeated, "replaying unchanged snapshots is idempotent")

    let backfilled = input("2026-11-05", income: .init(coWorkCents: 20_000, duoCents: 4_000), expenses: 2_000, fixedTarget: 30_000)
    let revised = try calculate([backfilled, secondDay], switchDay: "2026-11-05", through: "2026-11-06", openingBuffer: 1_000)
    try check(revised.days[0].grossIncomeCents == 24_000, "the second product is added to the original source day")
    try check(revised.days[0].depositCents == 12_000 && revised.days[0].todayRemainingCents == 9_000, "backfill recalculates both savings allocation and daily living")
    try check(revised.savedLivingThroughTodayCents == 18_000, "the corrected remainder contributes once to cumulative savings")
    try check(revised.days[1].bufferThroughYesterdayCents != initial.days[1].bufferThroughYesterdayCents, "backfill replays cumulative buffer from the opening")
}

private func testMonthBoundaryAndSourceDayMapping() throws {
    let result = try calculate([
        input("2026-11-30", income: .init(coWorkCents: 30_000, duoCents: 0), fixedTarget: 3_100),
        input("2026-12-01", income: .init(coWorkCents: 30_000, duoCents: 0), fixedTarget: 3_100)
    ], switchDay: "2026-11-30", through: "2026-12-01", openingBuffer: 700, openingFixed: 0)
    try check(result.days[1].sourceDay == "2026-11-29", "December 1 budget uses the November 29 actual income source")
    try check(result.days[0].dailyFixedTargetCents == 103, "November 30 budget uses November's day count and remainder")
    try check(result.days[1].dailyFixedTargetCents == 100, "December 1 budget uses December's 31-day target spread")
    try check(result.days[0].fixedReserveCents == 103, "November funding reaches the November daily target")
    try check(result.days[1].fixedReserveCents == 100, "December fixed funding starts a new budget-month pool")
    try check(result.days[1].bufferThroughYesterdayCents == result.days[0].bufferAtDayCloseCents, "buffer crosses month boundaries without resetting")
}

private func testRecordedIncomeAggregationAndSourceMapping() throws {
    func event(_ day: String, _ cents: Int64, native: Bool = true) -> IncomeDailyRecordedIncomeEvent {
        IncomeDailyRecordedIncomeEvent(
            budgetDay: day,
            amountCents: cents,
            isNativeTransaction: native
        )
    }

    let initialEvents = [
        event("2026-11-06", 7_000), // Before the current income split starts.
        event("2026-11-07", 5_000),
        event("2026-11-07", 3_000),
        event("2026-11-07", 1_000_000, native: false), // Imported projection.
        event("2026-12-01", 12_000)
    ]
    func aggregate(_ events: [IncomeDailyRecordedIncomeEvent]) throws -> [String: Int64] {
        try IncomeDailyBudgetCalculator.recordedIncomeBySourceDay(
            events: events,
            fromBudgetDay: "2026-11-07",
            throughBudgetDay: "2026-12-01",
            calendar: calendar
        )
    }

    let initial = try aggregate(initialEvents)
    try check(initial["2026-11-05"] == 8_000, "native income dated November 7 maps to its November 5 Hub source period")
    try check(initial["2026-11-29"] == 12_000, "December 1 local income maps across the month boundary to November 29")
    try check(initial.count == 2, "pre-switch and imported income are excluded from local income totals")
    let repeated = try aggregate(initialEvents)
    try check(repeated == initial, "re-reading the same local bills is idempotent")

    let edited = try aggregate([
        event("2026-11-06", 7_000),
        event("2026-11-07", 6_000),
        event("2026-11-07", 3_000),
        event("2026-12-01", 12_000)
    ])
    try check(edited["2026-11-05"] == 9_000, "editing a local bill replaces its amount on replay")

    let deleted = try aggregate([
        event("2026-11-06", 7_000),
        event("2026-11-07", 5_000),
        event("2026-12-01", 12_000)
    ])
    try check(deleted["2026-11-05"] == 5_000, "deleting a local bill removes its contribution on replay")

    let redated = try aggregate([
        event("2026-11-08", 5_000),
        event("2026-12-01", 12_000)
    ])
    try check(redated["2026-11-05"] == nil && redated["2026-11-06"] == 5_000,
        "changing a local bill's date moves it to the new source period")
}

private func testRecordedIncomeReplaysWithHubReports() throws {
    let first = input("2026-11-05", income: .init())
    let second = input("2026-11-06", income: .init())
    let localOnlyInput = input(
        "2026-11-07",
        income: .init(),
        recordedIncomeCents: 30_000,
        expenses: 500
    )
    let localOnly = try calculate(
        [first, second, localOnlyInput],
        switchDay: "2026-11-05",
        through: "2026-11-07"
    )
    try check(localOnly.today.sourceDay == "2026-11-05", "November 7 budget uses the November 5 source period")
    try check(localOnly.today.incomeStatus == .pending, "local income does not pretend missing Hub reports arrived")
    try check(localOnly.today.grossIncomeCents == 30_000, "local income remains available when all Hub apps are missing")
    try check(localOnly.today.depositCents == 15_000,
        "local income participates in the deposit split")
    try check(localOnly.today.fixedReserveCents == 10_167 && localOnly.today.livingBudgetCents == 4_833,
        "local income participates in fixed and living allocations")
    try check(localOnly.today.todayRemainingCents == 4_333 && localOnly.savedLivingThroughTodayCents == -16_001,
        "local income updates today's living balance; the earlier zero days fund fixed costs and carry negative balances")

    let partialReport = input(
        "2026-11-07",
        income: .init(coWorkCents: 2_500),
        recordedIncomeCents: 30_000,
        expenses: 500
    )
    let revisedProduct = input(
        "2026-11-07",
        income: .init(coWorkCents: 4_000, duoCents: 500),
        recordedIncomeCents: 30_000,
        expenses: 500
    )
    let revised = try calculate(
        [first, second, revisedProduct],
        switchDay: "2026-11-05",
        through: "2026-11-07"
    )
    let repeated = try calculate(
        [first, second, revisedProduct],
        switchDay: "2026-11-05",
        through: "2026-11-07"
    )
    try check(partialReport.income.recordedIncomeCents == 30_000,
        "a later partial Hub report keeps the local income as a separate amount")
    try check(revised == repeated, "replaying a corrected product report does not add local income again")
    try check(revised.today.incomeStatus == .ready && revised.today.grossIncomeCents == 34_500,
        "a revised Hub product replaces its earlier value while local income is added once")
    try check(revised.today.depositCents == 17_250,
        "corrected source income recalculates the deposit")
    try check(revised.today.fixedReserveCents == 10_167 && revised.today.livingBudgetCents == 7_083,
        "corrected source income recalculates fixed and living allocations")
    try check(revised.today.todayRemainingCents == 6_583 && revised.savedLivingThroughTodayCents == -13_751,
        "corrected source income replays today's and cumulative savings")
}

private func testInvalidOrMissingInput() throws {
    expectThrows({
        _ = try calculate([
            input("2026-11-05", income: .init(coWorkCents: 1_000, duoCents: 0)),
            input("2026-11-07", income: .init(coWorkCents: 1_000, duoCents: 0))
        ], switchDay: "2026-11-05", through: "2026-11-07")
    }, "a missing replay day is not zero")

    expectThrows({
        _ = try calculate([
            input("2026-11-05", income: .init(coWorkCents: 1_000, duoCents: 0), sourceDay: "2026-11-04")
        ])
    }, "source day must be exactly two Beijing days earlier")

    expectThrows({
        _ = try calculate([
            input("2026-11-05", income: .init(coWorkCents: 1_000, duoCents: 0), expenses: -1)
        ])
    }, "eligible expense cannot be negative")

    expectThrows({
        _ = try calculate([
            input("2026-11-05", income: .init(), recordedIncomeCents: -1)
        ])
    }, "recorded income cannot be negative")
}

private func testNegativeLivingBudgetAccumulation() throws {
    let deficitDay1 = input("2026-11-05", income: .init())
    let deficitDay2 = input("2026-11-06", income: .init())
    let partialDay = input("2026-11-07", income: .init(coWorkCents: 10_000))
    let recoveryDay = input("2026-11-08", income: .init(coWorkCents: 100_000))

    let throughTwo = try calculate([deficitDay1, deficitDay2], openingFixed: 0)
    try check(throughTwo.days[0].livingBudgetCents == -10_167 && throughTwo.days[0].todayRemainingCents == -10_167,
        "a zero-income day starts living budget negative from full fixed funding")
    try check(throughTwo.days[1].todayRemainingCents == -10_167, "a second short day keeps its own negative balance")
    try check(throughTwo.savedLivingThroughTodayCents == -20_334 && throughTwo.todaySavedLivingCents == -20_334,
        "consecutive short days accumulate the negative balance")

    let throughThree = try calculate([deficitDay1, deficitDay2, partialDay], openingFixed: 0)
    try check(throughThree.days[2].todayRemainingCents == -5_167, "a partial income day can still fall short of the fixed share")
    try check(throughThree.savedLivingThroughTodayCents == -25_501 && throughThree.todaySavedLivingCents == -25_501,
        "the negative accumulation deepens before recovery")

    let recovered = try calculate([deficitDay1, deficitDay2, partialDay, recoveryDay], openingFixed: 0)
    try check(recovered.days[3].todayRemainingCents == 39_833, "the recovery day has a positive living balance")
    try check(recovered.savedLivingThroughTodayCents == 14_332, "a positive day accumulates the signed balances back toward positive")
    try check(recovered.todaySavedLivingCents == 14_332, "today's saved display follows the recovered cumulative")
}

private func testReserveReclaimConservation() throws {
    let day1 = input("2026-11-05", income: .init(coWorkCents: 100_000))
    let day2 = input("2026-11-06", income: .init(coWorkCents: 50_000), expenses: 4_000)
    let result = try calculate([day1, day2], openingFixed: 0)
    try check(result.days[0].livingBudgetCents == 39_833, "the first day's living budget includes the old ten-percent reserve")
    try check(result.days[1].livingBudgetCents == 14_833, "the second day's living budget includes its reserve")

    // Old-rule replay for the same inputs kept the 10% reserve:
    // day1 living 29_833; day2 living 9_833 minus 4_000 expenses.
    let oldCumulative = Int64(29_833) + Int64(9_833 - 4_000)
    let reclaimTotal = Int64(100_000 / 10) + Int64(50_000 / 10)
    try check(result.savedLivingThroughTodayCents == oldCumulative + reclaimTotal,
        "the reclaimed reserve lands in cumulative savings exactly once")
}
