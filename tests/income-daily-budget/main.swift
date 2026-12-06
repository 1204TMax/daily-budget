import Foundation

private var calendar: Calendar = {
    var value = Calendar(identifier: .gregorian)
    value.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    return value
}()

/// Rules chosen for the tests only: neutral amounts, and the dates the scenarios below
/// name. Tests pass them explicitly, so they pass under any BudgetConfiguration.
private let fixtureRules = IncomeDailyBudgetRules(
    fixedDailyReserveCents: 30_000,
    fixedDailyReserveStartDay: "2026-11-23",
    netIncomeDepositStartDay: "2026-11-20",
    negativeNetIncomeSplitStartDay: "2026-11-21"
)

private struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

private func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    guard condition() else { throw TestFailure(description: message) }
}

/// `deposit + fixedReserve + livingBudget == grossIncome` must hold for every ready day.
private func checkIdentity(_ day: IncomeDailyBudgetDayResult, _ message: String) throws {
    guard let deposit = day.depositCents,
          let fixed = day.fixedReserveCents,
          let living = day.livingBudgetCents else {
        throw TestFailure(description: "identity needs a ready day: \(message)")
    }
    try check(deposit + fixed + living == day.grossIncomeCents, message)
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
            recordedIncomeCents: recordedIncomeCents ?? income.recordedIncomeCents,
            refundCents: income.refundCents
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
    openingFixed: Int64? = 0,
    rules: IncomeDailyBudgetRules = fixtureRules
) throws -> IncomeDailyBudgetResult {
    guard let first = inputs.first, let last = inputs.last else { fatalError("test needs at least one input") }
    return try IncomeDailyBudgetCalculator.calculate(
        inputs: inputs,
        switchBudgetDay: switchDay ?? first.budgetDay,
        openingBufferCents: openingBuffer,
        openingFixedFundingCents: openingFixed,
        throughBudgetDay: through ?? last.budgetDay,
        calendar: calendar,
        rules: rules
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

private func expectNegativeRefund(_ operation: () throws -> Void, _ message: String) {
    do {
        try operation()
        fatalError("Expected negativeRefund: \(message)")
    } catch let error as IncomeDailyBudgetCalculatorError {
        guard case .negativeRefund = error else {
            fatalError("Expected negativeRefund for \(message), got \(error)")
        }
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
    try testRefundOnlyDayReducesLivingAndSavings()
    try testPositiveIncomeWithRefund()
    try testNegativeNetProceedsKeepFullDebt()
    try testRefundWithFixedTarget()
    try testRefundKeepsDepositOnPreRefundIncome()
    try testRefundReplayIsIdempotent()
    try testRefundDeductionsAccumulateAcrossDays()
    try testNegativeRefundRejected()
    try testNetIncomeDepositStartsOnNovember20()
    try testFutureRefundSharesAffectBothBalances()
    try testFixedDailyReserveStartsOnNovember23()
    try testFixedMonthlyTargetsFollowCalendar()
    try testFixedMonthSpendingAndLivingExpenses()
    try testActualSpendingReconcilesAcrossMonths()
    try testMonthEndFixedShortfallIsCoveredFromDeposit()
    try testFreshInstallRulesHaveNoHistory()
    try testConfiguredReserveCanDifferFromTheFixture()
    try testInvalidRulesAreRejected()
    print("PASS: 32 income daily budget scenarios")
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
        input("2026-11-05", income: .init(coWorkCents: 14_167, duoCents: 0), fixedTarget: 425_000)
    ]).today
    try check(exactThreshold.dailyFixedTargetCents == 14_167, "30-day target is distributed exactly")
    try check(exactThreshold.depositCents == 7_083, "half of a low income is still saved")
    try check(exactThreshold.fixedReserveCents == 14_167, "fixed costs are always pre-reserved in full")
    try check(exactThreshold.livingBudgetCents == -7_083, "income below the fixed share leaves the living budget negative")

    let zero = try calculate([
        input("2026-11-05", income: .init(coWorkCents: 0, duoCents: 0), fixedTarget: 425_000)
    ], openingBuffer: 2_500).today
    try check(zero.incomeStatus == .ready && zero.budgetStatus == .ready, "a complete zero is not pending")
    try check(zero.grossIncomeCents == 0 && zero.livingBudgetCents == -14_167, "zero income still funds fixed costs and leaves living negative")
    try check(zero.bufferIncludingTodayCents == 0, "the unfunded living share consumes the existing buffer")

    // Updated for the refund formula: net income below zero is no longer clamped to
    // `max(0, grossIncome)` before reaching living money. The whole negative balance
    // now lands in the living budget instead of disappearing.
    let negative = try calculate([
        input("2026-11-05", income: .init(coWorkCents: -500, duoCents: 0), fixedTarget: 425_000)
    ]).today
    try check(negative.incomeStatus == .ready && negative.grossIncomeCents == -500, "negative published proceeds are retained in net income")
    try check(negative.depositCents == 0, "negative net income deposits nothing")
    try check(negative.livingBudgetCents == -14_667, "negative net income is carried in full into living money and fixed costs are still funded")
    try check(negative.todayRemainingCents == -14_667, "today's remaining keeps the full negative net income")
    try checkIdentity(negative, "a negative day still satisfies deposit + fixed + living == net income")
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
            from: "2026-09-01",
            through: "2026-09-30",
            fixedTarget: 425_000,
            overrides: Dictionary(uniqueKeysWithValues: (1...30).map { day in
                let key = String(format: "2026-09-%02d", day)
                return (key, input(key, income: .init(coWorkCents: 1_000_000, duoCents: 0), fixedTarget: 425_000))
            })
        ),
        switchDay: "2026-09-01",
        through: "2026-09-30",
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
    try check(firstDay.today.todayRemainingCents == 56_633, "today's signed living balance is the remainder after one expense deduction")
    try check(firstDay.savedLivingThroughTodayCents == 56_633, "the cumulative display includes today's remainder without old balance")
    try check(firstDay.todaySavedLivingCents == 56_633, "without historical debt today's saved amount equals the day's balance")
    try check(firstDay.today.fixedReserveCents == 14_167, "the prior opening funding does not change the daily deduction")
    try check(firstDay.today.fixedReserveCents! + 40_333 == 54_500, "the confirmed fixed funding is counted once")

    let afterMidnight = try calculate([november5, input("2026-11-06")], openingFixed: 40_333)
    try check(afterMidnight.savedLivingThroughTodayCents == 42_466, "midnight carries the signed balances including the new day's fixed deficit")
    try check(afterMidnight.todaySavedLivingCents == -14_167, "a day whose fixed funding exceeds its income shows a negative saved amount")

    let pendingToday = try calculate([november5, input("2026-11-06", income: .init())], openingFixed: 40_333)
    try check(pendingToday.savedLivingThroughTodayCents == 42_466, "a zero-income day adds its fixed funding deficit to the cumulative balance")

    let november6 = input("2026-11-06", income: .init(coWorkCents: 100_000, duoCents: 0), expenses: 100_000)
    let overspentDay = try calculate([november5, november6], openingFixed: 40_333)
    try check(overspentDay.days[1].todayRemainingCents == -64_167, "today's signed living balance keeps the full overspend")
    try check(overspentDay.savedLivingThroughTodayCents == -7_534, "cumulative savings add the signed daily balance without a zero floor")

    let sameIncomeWithoutSpending = try calculate([
        november5,
        input("2026-11-06", income: .init(coWorkCents: 100_000, duoCents: 0), expenses: 0)
    ], openingFixed: 40_333)
    try check(
        overspentDay.days[1].depositCents == 50_000 && overspentDay.days[1].depositCents == sameIncomeWithoutSpending.days[1].depositCents,
        "living expenses do not change the daily deposit"
    )
    try check(
        overspentDay.days[1].fixedReserveCents == 14_167 && overspentDay.days[1].fixedReserveCents == sameIncomeWithoutSpending.days[1].fixedReserveCents,
        "living expenses do not change the daily fixed allocation"
    )

    let november7 = input("2026-11-07", income: .init(coWorkCents: 100_000, duoCents: 0), expenses: 0)
    let afterPositiveDay = try calculate([november5, november6, november7], openingFixed: 40_333)
    try check(afterPositiveDay.days[2].todayRemainingCents == 35_833, "the following day's positive living balance is available")
    try check(afterPositiveDay.savedLivingThroughTodayCents == 28_299, "the following day's savings offset the carried deficit exactly once")
    try check(afterPositiveDay.todaySavedLivingCents == 28_299, "today's saved display also subtracts the prior negative cumulative balance")

    let backdatedExpense = input("2026-11-06", income: .init(coWorkCents: 100_000), expenses: 110_000)
    let historyRevised = try calculate([november5, backdatedExpense, november7], openingFixed: 40_333)
    try check(historyRevised.todaySavedLivingCents == 18_299 && historyRevised.savedLivingThroughTodayCents == 18_299,
        "a backdated expense changes both today's saved amount and the cumulative balance")

    let heavyOverspend = input("2026-11-06", income: .init(coWorkCents: 100_000), expenses: 200_000)
    let smallPositiveDay = input("2026-11-07", income: .init(coWorkCents: 10_000), fixedTarget: 0)
    let debtRemaining = try calculate([november5, heavyOverspend, smallPositiveDay], openingFixed: 40_333)
    try check(debtRemaining.today.todayRemainingCents == 5_000, "the daily living balance stays separately available")
    try check(debtRemaining.todaySavedLivingCents == -102_534 && debtRemaining.savedLivingThroughTodayCents == -102_534,
        "both saved displays remain negative until the carried deficit is covered")

    let november8 = input("2026-11-08", income: .init(coWorkCents: 100_000), expenses: 0)
    let debtCleared = try calculate([november5, november6, november7, november8], openingFixed: 40_333)
    try check(debtCleared.todaySavedLivingCents == debtCleared.today.todayRemainingCents,
        "after debt is covered it is not subtracted again on subsequent days")
    try check(debtCleared.savedLivingThroughTodayCents == 64_132, "cumulative savings continue from the covered balance")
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
    try check(result.days[0].livingBudgetCents == -14_167 && result.days[0].depositCents == 0, "a zero-income day still funds fixed costs out of living")
    try check(result.days[0].bufferThroughYesterdayCents == 1_000, "known opening is preserved")
    try check(result.days[1].incomeStatus == .pending && result.days[1].grossIncomeCents == 20_000, "one published app is enough to calculate the day's allocation")
    try check(result.days[1].budgetStatus == .ready && result.days[1].fixedReserveCents == 14_167, "a missing day does not block later fixed funding")
    try check(result.days[1].depositCents == 10_000 && result.days[1].bufferIncludingTodayCents == 0, "the reported amount funds the usual allocations")
    try check(result.today.budgetStatus == .ready && result.today.livingBudgetCents == -20_000, "a new month still reserves the full 300.00 when income is low")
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
        input("2026-09-30", income: .init(coWorkCents: 30_000, duoCents: 0), fixedTarget: 3_100),
        input("2026-10-01", income: .init(coWorkCents: 30_000, duoCents: 0), fixedTarget: 3_100)
    ], switchDay: "2026-09-30", through: "2026-10-01", openingBuffer: 700, openingFixed: 0)
    try check(result.days[1].sourceDay == "2026-09-29", "the October 1 budget uses the September 29 actual income source")
    try check(result.days[0].dailyFixedTargetCents == 103, "the September 30 budget uses September's day count and remainder")
    try check(result.days[1].dailyFixedTargetCents == 100, "the October 1 budget uses October's 31-day target spread")
    try check(result.days[0].fixedReserveCents == 103, "September funding reaches its daily target")
    try check(result.days[1].fixedReserveCents == 100, "October fixed funding starts a new budget-month pool")
    try check(result.days[1].bufferThroughYesterdayCents == result.days[0].bufferAtDayCloseCents, "buffer crosses month boundaries without resetting")
}

private func testRecordedIncomeAggregationAndSourceMapping() throws {
    func event(_ day: String, _ cents: Int64) -> IncomeDailyRecordedIncomeEvent {
        IncomeDailyRecordedIncomeEvent(
            budgetDay: day,
            amountCents: cents
        )
    }

    let initialEvents = [
        event("2026-10-31", 7_000),
        event("2026-11-01", 9_000), // Imported ordinary income from the main ledger.
        event("2026-11-07", 5_000),
        event("2026-11-07", 3_000),
        event("2026-12-01", 12_000)
    ]
    func aggregate(_ events: [IncomeDailyRecordedIncomeEvent]) throws -> [String: Int64] {
        try IncomeDailyBudgetCalculator.recordedIncomeBySourceDay(
            events: events,
            fromBudgetDay: "2026-11-01",
            throughBudgetDay: "2026-12-01",
            calendar: calendar
        )
    }

    let initial = try aggregate(initialEvents)
    try check(initial["2026-11-05"] == 8_000, "income dated November 7 maps to its November 5 Hub source period")
    try check(initial["2026-10-30"] == 9_000 && initial["2026-10-29"] == nil,
        "November 1 imported income is included but October 31 stays outside the home budget")
    try check(initial["2026-11-29"] == 12_000, "December 1 local income maps across the month boundary to November 29")
    try check(initial.count == 3, "each ledger income belongs to one budget day")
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
    try check(localOnly.today.fixedReserveCents == 14_167 && localOnly.today.livingBudgetCents == 833,
        "local income participates in fixed and living allocations")
    try check(localOnly.today.todayRemainingCents == 333 && localOnly.savedLivingThroughTodayCents == -28_001,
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
    try check(revised.today.fixedReserveCents == 14_167 && revised.today.livingBudgetCents == 3_083,
        "corrected source income recalculates fixed and living allocations")
    try check(revised.today.todayRemainingCents == 2_583 && revised.savedLivingThroughTodayCents == -25_751,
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
    try check(throughTwo.days[0].livingBudgetCents == -14_167 && throughTwo.days[0].todayRemainingCents == -14_167,
        "a zero-income day starts living budget negative from full fixed funding")
    try check(throughTwo.days[1].todayRemainingCents == -14_167, "a second short day keeps its own negative balance")
    try check(throughTwo.savedLivingThroughTodayCents == -28_334 && throughTwo.todaySavedLivingCents == -28_334,
        "consecutive short days accumulate the negative balance")

    let throughThree = try calculate([deficitDay1, deficitDay2, partialDay], openingFixed: 0)
    try check(throughThree.days[2].todayRemainingCents == -9_167, "a partial income day can still fall short of the fixed share")
    try check(throughThree.savedLivingThroughTodayCents == -37_501 && throughThree.todaySavedLivingCents == -37_501,
        "the negative accumulation deepens before recovery")

    let recovered = try calculate([deficitDay1, deficitDay2, partialDay, recoveryDay], openingFixed: 0)
    try check(recovered.days[3].todayRemainingCents == 35_833, "the recovery day has a positive living balance")
    try check(recovered.savedLivingThroughTodayCents == -1_668, "a positive day accumulates the signed balances back toward positive")
    try check(recovered.todaySavedLivingCents == -1_668, "today's saved display follows the recovered cumulative")
}

private func testReserveReclaimConservation() throws {
    let day1 = input("2026-11-05", income: .init(coWorkCents: 100_000))
    let day2 = input("2026-11-06", income: .init(coWorkCents: 50_000), expenses: 4_000)
    let result = try calculate([day1, day2], openingFixed: 0)
    try check(result.days[0].livingBudgetCents == 35_833, "the first day's living budget includes the old ten-percent reserve")
    try check(result.days[1].livingBudgetCents == 10_833, "the second day's living budget includes its reserve")

    // Old-rule replay for the same inputs kept the 10% reserve:
    // day1 living 25_833; day2 living 5_833 minus 4_000 expenses.
    let oldCumulative = Int64(25_833) + Int64(5_833 - 4_000)
    let reclaimTotal = Int64(100_000 / 10) + Int64(50_000 / 10)
    try check(result.savedLivingThroughTodayCents == oldCumulative + reclaimTotal,
        "the reclaimed reserve lands in cumulative savings exactly once")
}

private func testRefundOnlyDayReducesLivingAndSavings() throws {
    let quietDay = input("2026-11-05", income: .init(coWorkCents: 0, duoCents: 0), fixedTarget: 0)
    let refundDay = input(
        "2026-11-05",
        income: .init(coWorkCents: -10_000, duoCents: 0, refundCents: 10_000),
        fixedTarget: 0
    )

    let quiet = try calculate([quietDay]).today
    let refunded = try calculate([refundDay]).today
    try check(quiet.livingBudgetCents == 0 && quiet.todayRemainingCents == 0,
        "a day with no income and no refund allocates nothing")
    try check(refunded.grossIncomeCents == -10_000,
        "displayed income stays at the net -100.00 the hub already reported")
    try check(refunded.refundCents == 10_000, "the day result exposes the full 100.00 refund")
    try check(refunded.depositCents == 0,
        "a -100.00 net day with a 100.00 refund leaves zero pre-refund income to deposit")
    try check(refunded.fixedReserveCents == 0, "no fixed target means no fixed reserve")
    try check(refunded.livingBudgetCents == -10_000, "the refund is charged in full to living money")
    try check(refunded.todayRemainingCents == -10_000, "today's remaining drops by the full refund")
    try check(refunded.todayRemainingCents! - quiet.todayRemainingCents! == -10_000,
        "the refund-only day lowers today's remaining by exactly the refund")
    try checkIdentity(refunded, "the refund-only day still balances against its net income")

    let quietSecond = input("2026-11-06", income: .init(coWorkCents: 0, duoCents: 0), fixedTarget: 0)
    let refundSecond = input(
        "2026-11-06",
        income: .init(coWorkCents: -10_000, duoCents: 0, refundCents: 10_000),
        fixedTarget: 0
    )
    let quietPair = try calculate([quietDay, quietSecond], switchDay: "2026-11-05", through: "2026-11-06")
    let refundedPair = try calculate([quietDay, refundSecond], switchDay: "2026-11-05", through: "2026-11-06")
    try check(quietPair.savedLivingThroughTodayCents == 0, "two quiet days save nothing")
    try check(refundedPair.savedLivingThroughTodayCents == -10_000,
        "cumulative savings include the refund deduction")
    try check(refundedPair.savedLivingThroughTodayCents! - quietPair.savedLivingThroughTodayCents! == -10_000,
        "the cumulative saved amount drops by the full refund")
}

private func testPositiveIncomeWithRefund() throws {
    let day = try calculate([
        input(
            "2026-11-05",
            income: .init(coWorkCents: 90_000, duoCents: 0, refundCents: 10_000),
            fixedTarget: 0
        )
    ]).today
    try check(day.grossIncomeCents == 90_000, "displayed income is the net 900.00 the hub already reduced by the refund")
    try check(day.refundCents == 10_000, "the refund amount is reported on the day result")
    try check(day.depositCents == 50_000, "the deposit is half of the 1,000.00 pre-refund income")
    try check(day.fixedReserveCents == 0, "no fixed target means no fixed reserve")
    try check(day.livingBudgetCents == 40_000, "living money is the remainder after the full refund")
    try check(day.todayRemainingCents == 40_000, "without expenses today's remaining equals the living budget")
    try checkIdentity(day, "deposit + fixed + living stay equal to the 900.00 net income")
    try check(day.depositCents! + day.fixedReserveCents! + day.livingBudgetCents! == 90_000,
        "the identity resolves to exactly 900.00")

    let overspent = try calculate([
        input(
            "2026-11-05",
            income: .init(coWorkCents: 90_000, duoCents: 0, refundCents: 10_000),
            expenses: 15_000,
            fixedTarget: 0
        )
    ]).today
    try check(overspent.todayRemainingCents == 25_000,
        "eligible living expenses are deducted once from the refund-reduced living budget")
}

private func testNegativeNetProceedsKeepFullDebt() throws {
    let noFixed = try calculate([
        input("2026-11-05", income: .init(coWorkCents: -10_000, duoCents: 0), fixedTarget: 0)
    ]).today
    try check(noFixed.grossIncomeCents == -10_000, "net proceeds below zero are kept as reported")
    try check(noFixed.refundCents == 0, "a day without a refund card reports zero")
    try check(noFixed.depositCents == 0, "nothing is deposited out of negative income")
    try check(noFixed.livingBudgetCents == -10_000,
        "the old max(0, grossIncome) clamp no longer hides the 100.00 loss")
    try check(noFixed.todayRemainingCents == -10_000, "the whole 100.00 loss reaches today's remaining")
    try checkIdentity(noFixed, "a loss day balances against its net income")

    let withFixed = try calculate([
        input("2026-11-05", income: .init(coWorkCents: -10_000, duoCents: 0), fixedTarget: 425_000)
    ], openingFixed: 0).today
    try check(withFixed.fixedReserveCents == 14_167, "fixed costs are still reserved in full on a loss day")
    try check(withFixed.livingBudgetCents == -24_167, "living money carries both the loss and the fixed reserve")
    try check(withFixed.todayRemainingCents == -24_167, "today's remaining inherits the full loss")
    try checkIdentity(withFixed, "a loss day with fixed costs balances against its net income")
}

private func testRefundWithFixedTarget() throws {
    let withoutRefund = try calculate([
        input("2026-11-05", income: .init(coWorkCents: 220_000, duoCents: 0), fixedTarget: 425_000)
    ]).today
    let withRefund = try calculate([
        input(
            "2026-11-05",
            income: .init(coWorkCents: 200_000, duoCents: 0, refundCents: 20_000),
            fixedTarget: 425_000
        )
    ]).today
    try check(withoutRefund.fixedReserveCents == 14_167 && withRefund.fixedReserveCents == 14_167,
        "the fixed reserve ignores the refund and stays at the daily target")
    try check(withoutRefund.depositCents == withRefund.depositCents,
        "both days share the same 2,200.00 pre-refund income, so the deposit is unchanged")
    try check(withRefund.livingBudgetCents! - withoutRefund.livingBudgetCents! == -20_000,
        "the 200.00 refund is absorbed entirely by living money")
    try check(withRefund.todayRemainingCents! - withoutRefund.todayRemainingCents! == -20_000,
        "today's remaining inherits the full refund drop")
    try checkIdentity(withRefund, "the refund day balances against its 2,000.00 net income")
    try checkIdentity(withoutRefund, "the no-refund day balances against its 2,200.00 net income")

    let sameNetProceeds = try calculate([
        input("2026-11-05", income: .init(coWorkCents: 200_000, duoCents: 0), fixedTarget: 425_000)
    ]).today
    try check(sameNetProceeds.fixedReserveCents == withRefund.fixedReserveCents,
        "the fixed reserve depends only on the target, not on the refund or the deposit share")
    try check(sameNetProceeds.livingBudgetCents == 85_833 && withRefund.livingBudgetCents == 75_833,
        "refund days and plain days keep their own living budgets")
}

private func testRefundKeepsDepositOnPreRefundIncome() throws {
    let noRefundEquivalent = try calculate([
        input("2026-11-05", income: .init(coWorkCents: 100_000, duoCents: 0), fixedTarget: 0)
    ]).today
    let refundDay = try calculate([
        input(
            "2026-11-05",
            income: .init(coWorkCents: 90_000, duoCents: 0, refundCents: 10_000),
            fixedTarget: 0
        )
    ]).today
    try check(noRefundEquivalent.depositCents == 50_000 && refundDay.depositCents == 50_000,
        "the deposit is split on pre-refund income, so the refund leaves it untouched")
    try check(refundDay.livingBudgetCents! - noRefundEquivalent.livingBudgetCents! == -10_000,
        "the refund moves value out of living money only")
    try check(refundDay.todayRemainingCents! - noRefundEquivalent.todayRemainingCents! == -10_000,
        "today's remaining reflects only the refund difference")
    try checkIdentity(refundDay, "the refund day still balances")

    // Proceeds are already net of refunds, so a day that keeps the same *net* proceeds
    // along with a refund has a higher pre-refund income and therefore a larger deposit.
    // The full-refund living drop above is measured against the pre-refund-equivalent day,
    // which is exactly the counterfactual "if there had been no refund".
    let sameNet = try calculate([
        input(
            "2026-11-05",
            income: .init(coWorkCents: 100_000, duoCents: 0, refundCents: 10_000),
            fixedTarget: 0
        )
    ]).today
    try check(sameNet.grossIncomeCents == 100_000 && sameNet.depositCents == 55_000,
        "for identical net proceeds the refund raises pre-refund income, so the deposit follows it")
    try check(sameNet.livingBudgetCents == 45_000, "living money is the remainder minus the refund")
    try checkIdentity(sameNet, "identical net proceeds plus a refund still balances")
}

private func testRefundReplayIsIdempotent() throws {
    let firstDay = input(
        "2026-11-05",
        income: .init(coWorkCents: 120_000, duoCents: 5_000, refundCents: 7_500),
        expenses: 3_000,
        fixedTarget: 425_000
    )
    let secondDay = input(
        "2026-11-06",
        income: .init(coWorkCents: -8_000, duoCents: 0, refundCents: 8_000),
        fixedTarget: 0
    )
    let initial = try calculate([firstDay, secondDay], switchDay: "2026-11-05", through: "2026-11-06", openingBuffer: 1_000)
    let repeated = try calculate([firstDay, secondDay], switchDay: "2026-11-05", through: "2026-11-06", openingBuffer: 1_000)
    try check(initial == repeated, "replaying identical refund inputs is idempotent")
    try check(initial.days.map(\.refundCents) == [7_500, 8_000], "the refunds survive the replay unchanged")
    try check(initial.savedLivingThroughTodayCents == repeated.savedLivingThroughTodayCents,
        "cumulative savings are identical after a replay")
    try check(initial.savedLivingThroughTodayCents == 33_583,
        "the replayed cumulative keeps each refund deduction exactly once")
}

private func testRefundDeductionsAccumulateAcrossDays() throws {
    let day1 = input("2026-11-05", income: .init(coWorkCents: 100_000, duoCents: 0), fixedTarget: 0)
    let day2 = input(
        "2026-11-06",
        income: .init(coWorkCents: 40_000, duoCents: 0, refundCents: 20_000),
        fixedTarget: 0
    )
    let day3 = input(
        "2026-11-07",
        income: .init(coWorkCents: -10_000, duoCents: 0, refundCents: 10_000),
        fixedTarget: 0
    )
    let refunded = try calculate([day1, day2, day3], switchDay: "2026-11-05", through: "2026-11-07")
    try check(refunded.days.map(\.todayRemainingCents) == ([50_000, 10_000, -10_000] as [Int64?]),
        "each day keeps its own refund-reduced living balance")
    try check(refunded.savedLivingThroughTodayCents == 50_000,
        "cumulative savings add every refund-reduced day")

    // Counterfactual with no refund at all: the refunded amounts would have stayed as
    // proceeds, so pre-refund income is unchanged and only living money differs.
    let counterfactual = try calculate([
        day1,
        input("2026-11-06", income: .init(coWorkCents: 60_000, duoCents: 0), fixedTarget: 0),
        input("2026-11-07", income: .init(coWorkCents: 0, duoCents: 0), fixedTarget: 0)
    ], switchDay: "2026-11-05", through: "2026-11-07")
    try check(counterfactual.savedLivingThroughTodayCents == 80_000,
        "the counterfactual keeps the full pre-refund split")
    try check(refunded.savedLivingThroughTodayCents! - counterfactual.savedLivingThroughTodayCents! == -30_000,
        "the cumulative saved amount carries every day's refund deduction")
    for day in refunded.days {
        try checkIdentity(day, "day \(day.budgetDay) balances after its refund")
    }
}

private func testNegativeRefundRejected() throws {
    expectNegativeRefund({
        _ = try calculate([
            input("2026-11-05", income: .init(coWorkCents: 1_000, duoCents: 0, refundCents: -1))
        ])
    }, "a negative refund cannot be added back to pre-refund income")

    expectNegativeRefund({
        _ = try calculate([
            input("2026-11-05", income: .init(coWorkCents: 0, duoCents: 0), fixedTarget: 0),
            input("2026-11-06", income: .init(coWorkCents: 1_000, duoCents: 0, refundCents: -25))
        ], switchDay: "2026-11-05", through: "2026-11-06")
    }, "a negative refund on a later replay day is rejected too")
}


private func testNetIncomeDepositStartsOnNovember20() throws {
    let reportedIncome = IncomeDailyIncomeSnapshot(coWorkCents: 55_884, duoCents: 0, refundCents: 26_716)
    let inputs = [
        input("2026-11-19", income: reportedIncome),
        input("2026-11-20", income: reportedIncome),
        input("2026-11-21", income: .init(coWorkCents: -5_001, duoCents: 0, refundCents: 8_000)),
    ]
    let result = try calculate(inputs, switchDay: "2026-11-19", through: "2026-11-21")
    let previous = result.days[0]
    let corrected = result.days[1]
    let next = result.days[2]

    try check(previous.depositCents == 41_300 && previous.livingBudgetCents == 417,
              "replaying a day before the correction preserves the prior split")
    try check(corrected.grossIncomeCents == 55_884 && corrected.depositCents == 27_942,
              "November 20 deposits half of the actual net income")
    try check(corrected.fixedReserveCents == 14_167 && corrected.livingBudgetCents == 13_775,
              "fixed funding is reserved and the remaining net income funds living expenses")
    try check(next.depositCents == -2_500 && next.livingBudgetCents == -16_667,
              "starting November 21 negative net income also reduces the deposit, with the odd cent in living")
    for day in result.days {
        try checkIdentity(day, "the daily split balances against net income across the rule change")
    }
}


private func testFutureRefundSharesAffectBothBalances() throws {
    let refundDay = IncomeDailyIncomeSnapshot(coWorkCents: -2_000, duoCents: 0, refundCents: 9_500)
    let beforeBoundary = try calculate([input("2026-11-20", income: refundDay, fixedTarget: 0)])
    try check(beforeBoundary.today.depositCents == 0 && beforeBoundary.today.todayRemainingCents == -2_000,
              "the signed split does not apply to November 20")

    let first = input("2026-11-20", income: .init(coWorkCents: 20_000, duoCents: 0), fixedTarget: 0)
    let original = try calculate([
        first,
        input("2026-11-21", income: .init(coWorkCents: 6_000, duoCents: 0), expenses: 500, fixedTarget: 0),
    ])
    let refunded = try calculate([
        first,
        input("2026-11-21", income: refundDay, expenses: 500, fixedTarget: 0),
    ])
    try check(original.days[0] == refunded.days[0], "future refunds preserve the prior daily split")
    try check(original.today.depositCents! - refunded.today.depositCents! == 4_000,
              "the 80.00 developer refund reduces today's deposit and therefore the total by 40.00")
    try check(original.todaySavedLivingCents! - refunded.todaySavedLivingCents! == 4_000,
              "the refund reduces today's living savings by 40.00")
    try check(original.savedLivingThroughTodayCents! - refunded.savedLivingThroughTodayCents! == 4_000,
              "the refund reduces cumulative living savings by the same 40.00")
    try checkIdentity(refunded.today, "the merchant refund amount is not applied on top of net proceeds")
}

private func testFixedDailyReserveStartsOnNovember23() throws {
    let lastLegacyDay = input("2026-11-22", income: .init(coWorkCents: 100_000, duoCents: 0))
    let firstFixedDay = input("2026-11-23", income: .init(), fixedTarget: 1_000)
    let legacy = try calculate([lastLegacyDay], openingFixed: 250_000)
    let replay = try calculate([lastLegacyDay, firstFixedDay], openingFixed: 250_000)

    try check(legacy.today.fixedReserveCents == 14_166, "November 22 uses its original monthly target and remainder")
    try check(replay.days[0] == legacy.today, "adding a day under the new rule leaves the previous day's allocation intact")
    try check(replay.today.sourceDay == "2026-11-21", "fixed funding follows the budget day rather than the Hub income day")
    try check(replay.today.fixedReserveCents == 30_000 && replay.today.dailyFixedTargetCents == 30_000,
              "November 23 uses 300.00 even when a different target was frozen and no income has arrived")
    try check(replay.today.livingBudgetCents == -30_000, "the fixed reserve is allocated before living money despite zero income")
    try checkIdentity(replay.today, "the new daily allocations still balance against net income")

    let november = try calculate(fillDays(from: "2026-11-01", through: "2026-11-25"))
    let totals = try IncomeDailyBudgetCalculator.reconcile(november, expenses: IncomeBudgetExpenseTotals())
    try check(november.days.suffix(3).map(\.fixedReserveCents) == [30_000, 30_000, 30_000],
              "November 23 through 25 each reserve 300.00")
    try check(totals?.currentMonthFixedReserveCents == 401_672,
              "monthly contributions combine the 4,250.00 prorated target through November 22 with three 300.00 days")
}

private func testFixedMonthlyTargetsFollowCalendar() throws {
    let expectations: [(String, Int64?)] = [
        ("2026-11-22", nil),
        ("2026-11-23", 900_000),
        ("2026-12-01", 930_000),
        ("2027-02-01", 840_000),
        ("2028-02-01", 870_000)
    ]
    for (day, expected) in expectations {
        let target = try IncomeDailyBudgetCalculator.fixedMonthlyTargetCents(on: day, calendar: calendar, rules: fixtureRules)
        try check(target == expected, "the monthly target follows the number of calendar days on \(day)")
    }

    let december = try calculate(fillDays(from: "2026-12-01", through: "2026-12-31"))
    try check(december.days.allSatisfy { $0.fixedReserveCents == 30_000 }, "every December day reserves 300.00")
    try check(december.days.compactMap(\.fixedReserveCents).reduce(0, +) == 930_000,
              "a complete December reaches the calendar-derived monthly target exactly")
}

private func testMonthEndFixedShortfallIsCoveredFromDeposit() throws {
    let income = IncomeDailyIncomeSnapshot(coWorkCents: 100_000, duoCents: 0)
    // 700.00 against two in-range reserve days of 300.00: November is 200.00 short while it is
    // still open, and 400.00 short once its last day is funded.
    var expenses = IncomeBudgetExpenseTotals()
    try expenses.recordExpense(cents: 70_000, budgetDay: "2026-11-01", recordedDay: "2026-11-30",
                               isFixed: true, excludedFromLiving: true, rules: fixtureRules)
    try expenses.recordExpense(cents: 10_000, budgetDay: "2026-12-02", recordedDay: "2026-12-02",
                               isFixed: true, excludedFromLiving: true, rules: fixtureRules)

    // November is still open on its last budget day, so nothing moves yet.
    let openMonth = try calculate([input("2026-11-29", income: income), input("2026-11-30", income: income)])
    guard let open = try IncomeDailyBudgetCalculator.reconcile(openMonth, expenses: expenses) else {
        fatalError("Complete budget must reconcile")
    }
    try check(open.monthCloseTransferCents == 0 && open.depositCents == 100_000
                && open.fixedBalanceCents == -20_000 && open.currentMonthFixedBalanceCents == -10_000,
              "a shortfall stays in its own month until that month has ended")

    // Once December starts, November's 400.00 shortfall moves out of the deposit.
    let closed = try calculate([input("2026-11-30", income: income), input("2026-12-01", income: income)])
    guard let totals = try IncomeDailyBudgetCalculator.reconcile(closed, expenses: expenses) else {
        fatalError("Complete budget must reconcile")
    }
    try check(totals.monthCloseTransferCents == 40_000 && totals.depositCents == 60_000,
              "the closed month's shortfall is taken from the deposit balance")
    try check(totals.fixedBalanceCents == 20_000 && totals.currentMonthFixedReserveCents == 30_000
                && totals.currentMonthFixedBalanceCents == 20_000,
              "December 1 starts with only this month's funding")
    try check(totals.savedCents == 40_000 && totals.depositCents + totals.fixedBalanceCents + totals.savedCents == totals.remainingCents,
              "the transfer changes no living money and keeps the identity")

    // A backdated November bill grows the transfer; it never charges December.
    try expenses.recordExpense(cents: 5_000, budgetDay: "2026-11-15", recordedDay: "2026-12-03",
                               isFixed: true, excludedFromLiving: true, rules: fixtureRules)
    let backdated = try IncomeDailyBudgetCalculator.reconcile(closed, expenses: expenses)!
    try check(backdated.monthCloseTransferCents == 45_000 && backdated.depositCents == 55_000
                && backdated.currentMonthFixedBalanceCents == 20_000,
              "a late bill in a closed month is also covered from the deposit")

    // The deposit can only give what it holds; the rest stays as a fixed deficit.
    let thin = try calculate([input("2026-11-30"), input("2026-12-01")].map {
        input($0.budgetDay, income: IncomeDailyIncomeSnapshot(coWorkCents: 10_000, duoCents: 0))
    })
    var heavy = IncomeBudgetExpenseTotals()
    try heavy.recordExpense(cents: 80_000, budgetDay: "2026-11-01", recordedDay: nil, isFixed: true, excludedFromLiving: true, rules: fixtureRules)
    let capped = try IncomeDailyBudgetCalculator.reconcile(thin, expenses: heavy)!
    try check(capped.monthCloseTransferCents == 10_000 && capped.depositCents == 0 && capped.fixedBalanceCents == -10_000,
              "the transfer is limited to the deposit balance")

    // No shortfall, no transfer.
    let healthy = try IncomeDailyBudgetCalculator.reconcile(closed, expenses: IncomeBudgetExpenseTotals())!
    try check(healthy.monthCloseTransferCents == 0 && healthy.depositCents == 100_000, "a funded month leaves the deposit alone")
}

private func testFixedMonthSpendingAndLivingExpenses() throws {
    let fixtures: [(day: String, recordedDay: String?, cents: Int64, fixed: Bool, excluded: Bool)] = [
        ("2026-10-31", nil, 8_000, true, true),
        ("2026-11-01", nil, 1_000, true, true),
        ("2026-11-22", nil, 2_000, true, false),
        ("2026-11-22", "2026-11-23", 4_000, true, false),
        ("2026-11-23", nil, 3_000, true, false),
        ("2026-11-23", "2026-11-23", 5_000, true, false),
        ("2026-11-23", "2026-11-23", 700, false, false),
        ("2026-11-23", "2026-11-23", 600, false, true)
    ]

    var totals = IncomeBudgetExpenseTotals()
    for entry in fixtures {
        try totals.recordExpense(cents: entry.cents, budgetDay: entry.day, recordedDay: entry.recordedDay,
                                 isFixed: entry.fixed, excludedFromLiving: entry.excluded, rules: fixtureRules)
    }

    try check(totals.totalSpentCents == 24_300 && totals.fixedPaidFromReserveByMonth == ["2026-10": 8_000, "2026-11": 10_000],
              "actual spending includes all bills, and reserves are charged in the bill's month")
    try check(totals.livingCentsByDay == ["2026-11-22": 2_000, "2026-11-23": 3_700],
              "old expenses preserve their living effect, new fixed expenses and backdated entries are excluded")

    try totals.recordExpense(cents: 900, budgetDay: "2026-12-01", recordedDay: "2026-12-01",
                             isFixed: true, excludedFromLiving: false, rules: fixtureRules)
    try check(totals.fixedPaidFromReserveByMonth["2026-12"] == 900 && totals.livingCentsByDay["2026-12-01"] == nil,
              "only new-month fixed spending appears, and it never reduces living money")
}

private func testActualSpendingReconcilesAcrossMonths() throws {
    let novemberDay = "2026-11-30"
    let decemberDay = "2026-12-01"
    var expenses = IncomeBudgetExpenseTotals()
    try expenses.recordExpense(cents: 4_500, budgetDay: novemberDay, recordedDay: novemberDay,
                               isFixed: false, excludedFromLiving: false, rules: fixtureRules)
    try expenses.recordExpense(cents: 3_000, budgetDay: novemberDay, recordedDay: nil,
                               isFixed: true, excludedFromLiving: false, rules: fixtureRules)
    try expenses.recordExpense(cents: 35_000, budgetDay: novemberDay, recordedDay: novemberDay,
                               isFixed: true, excludedFromLiving: false, rules: fixtureRules)
    try expenses.recordExpense(cents: 2_000, budgetDay: novemberDay, recordedDay: novemberDay,
                               isFixed: false, excludedFromLiving: true, rules: fixtureRules)
    try expenses.recordExpense(cents: 10_000, budgetDay: decemberDay, recordedDay: decemberDay,
                               isFixed: true, excludedFromLiving: false, rules: fixtureRules)
    try expenses.recordExpense(cents: 3_500, budgetDay: decemberDay, recordedDay: decemberDay,
                               isFixed: false, excludedFromLiving: false, rules: fixtureRules)
    let income = IncomeDailyIncomeSnapshot(coWorkCents: 100_000, duoCents: 0)
    let budget = try calculate([novemberDay, decemberDay].map {
        input($0, income: income, expenses: expenses.livingCentsByDay[$0, default: 0])
    })
    guard let totals = try IncomeDailyBudgetCalculator.reconcile(budget, expenses: expenses) else {
        fatalError("Complete budget must reconcile")
    }
    try check(totals.incomeCents == 200_000 && totals.spentCents == 58_000, "all actual spending is counted once")
    try check(totals.depositCents == 95_000 && totals.fixedBalanceCents == 20_000 && totals.monthCloseTransferCents == 5_000,
              "November's 50.00 fixed shortfall is covered from the deposit once December starts")
    try check(totals.currentMonthFixedReserveCents == 30_000 && totals.currentMonthFixedBalanceCents == 20_000
                && totals.fixedBalanceCents == totals.currentMonthFixedBalanceCents,
              "December's card starts a new month and the closed month no longer owes anything")
    try check(totals.savedCents == 27_000 && totals.todaySavedCents == 16_500,
              "actual non-fixed spending outside the daily budget reduces cumulative savings")
    try check(totals.depositCents + totals.fixedBalanceCents + totals.savedCents == totals.remainingCents
                && totals.remainingCents + totals.spentCents == totals.incomeCents,
              "remaining allocations plus actual spending equal net income")
}

private func testFreshInstallRulesHaveNoHistory() throws {
    // A fresh install has no rule history and no fixed reserve, so nothing is owed for days that never happened.
    let fresh = IncomeDailyBudgetRules(
        fixedDailyReserveCents: 0,
        fixedDailyReserveStartDay: nil,
        netIncomeDepositStartDay: nil,
        negativeNetIncomeSplitStartDay: nil
    )
    try check(IncomeDailyBudgetCalculator.usesFixedDailyReserve(on: "2020-01-01", rules: fresh), "the daily reserve rule covers every day")
    try check(IncomeDailyBudgetCalculator.usesNetIncomeForDeposit(on: "2020-01-01", rules: fresh), "the net-income deposit rule covers every day")
    try check(IncomeDailyBudgetCalculator.splitsNegativeNetIncome(on: "2020-01-01", rules: fresh), "the signed split covers every day")
    let freshTarget = try IncomeDailyBudgetCalculator.fixedMonthlyTargetCents(on: "2026-12-01", calendar: calendar, rules: fresh)
    try check(freshTarget == 0, "the monthly target is zero")

    let firstDay = try calculate([input("2026-12-06")], rules: fresh)
    try check(firstDay.today.fixedReserveCents == 0 && firstDay.today.livingBudgetCents == 0
              && firstDay.today.todayRemainingCents == 0 && firstDay.today.budgetStatus == .ready,
              "a first day without income starts at zero instead of a negative balance")
    try check(firstDay.savedLivingThroughTodayCents == 0, "nothing is owed from earlier days")

    let withIncome = try calculate([input("2026-12-06", income: .init(coWorkCents: 40_000, duoCents: 0))], rules: fresh)
    try check(withIncome.today.depositCents == 20_000 && withIncome.today.livingBudgetCents == 20_000,
              "without a fixed reserve the net income is still split in half")
    try check(withIncome.today.usesNetIncomeForDeposit && withIncome.today.splitsNegativeNetIncome,
              "the day result reports the newest rules")
}

private func testConfiguredReserveCanDifferFromTheFixture() throws {
    let smaller = IncomeDailyBudgetRules(
        fixedDailyReserveCents: 5_000,
        fixedDailyReserveStartDay: "2026-12-01",
        netIncomeDepositStartDay: nil,
        negativeNetIncomeSplitStartDay: nil
    )
    let result = try calculate([input("2026-11-30"), input("2026-12-01")], rules: smaller)
    try check(result.days[0].fixedReserveCents == 14_166 && result.today.fixedReserveCents == 5_000,
              "the reserve follows the rules passed in, on both sides of their start day")
    let smallerTarget = try IncomeDailyBudgetCalculator.fixedMonthlyTargetCents(on: "2026-12-01", calendar: calendar, rules: smaller)
    try check(smallerTarget == 155_000, "the monthly target follows the configured amount and the calendar month")
}

private func testInvalidRulesAreRejected() throws {
    func run(_ rules: IncomeDailyBudgetRules) throws {
        _ = try calculate([input("2026-12-01")], rules: rules)
    }
    expectThrows({
        try run(IncomeDailyBudgetRules(fixedDailyReserveCents: -1, fixedDailyReserveStartDay: nil,
                                       netIncomeDepositStartDay: nil, negativeNetIncomeSplitStartDay: nil))
    }, "negative reserve")
    expectThrows({
        try run(IncomeDailyBudgetRules(fixedDailyReserveCents: 0, fixedDailyReserveStartDay: "2026-13-40",
                                       netIncomeDepositStartDay: nil, negativeNetIncomeSplitStartDay: nil))
    }, "invalid rule start day")
}
