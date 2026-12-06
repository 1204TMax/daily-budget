import Foundation

/// Built with the install's original monthly fixed target, so these fixtures
/// do not depend on BudgetConfiguration.
@MainActor
private func makeLedger(fileURL: URL? = nil, userDefaults: UserDefaults, now: Date) -> IncomeSavingsLedger {
    IncomeSavingsLedger(fileURL: fileURL, userDefaults: userDefaults, now: now, defaultFixedTargetCents: 425_000)
}

private func beijingDay(_ value: String) -> Date {
    let parts = value.split(separator: "-").compactMap { Int($0) }
    precondition(parts.count == 3)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))!
}

private func income(_ app: HubIncomeApp, _ day: String, _ amount: String) -> HubIncomeReport {
    HubIncomeReport(
        app: app,
        reportDate: day,
        dataDate: day,
        value: Decimal(string: amount, locale: Locale(identifier: "en_US_POSIX")),
        display: nil,
        state: .reported
    )
}

/// A refund-only report: no proceeds card, so the ledger can only react to the refund amount.
private func refund(_ app: HubIncomeApp, _ day: String, _ amount: String) -> HubIncomeReport {
    HubIncomeReport(
        app: app,
        reportDate: day,
        dataDate: nil,
        value: nil,
        display: nil,
        state: .missing,
        refundValue: Decimal(string: amount, locale: Locale(identifier: "en_US_POSIX")),
        refundState: .reported,
        refundDataDate: day
    )
}

@MainActor
private func runIncomeBudgetLedgerAccessors() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let suite = "IncomeBudgetLedgerAccessors.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suite) else { fatalError("test defaults unavailable") }
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("2026-11-04", forKey: IncomeSavingsLedger.startDayKey)
    defaults.set("2026-11-03", forKey: IncomeSavingsLedger.sourceStartDayKey)

    let fileURL = root.appendingPathComponent("IncomeSavingsLedger.json")
    let ledger = makeLedger(
        fileURL: fileURL,
        userDefaults: defaults,
        now: beijingDay("2026-11-05")
    )
    precondition(ledger.record(report: income(.cowork, "2026-11-03", "100.00"), now: beijingDay("2026-11-05")))
    precondition(ledger.record(report: income(.duo, "2026-11-03", "50.00"), now: beijingDay("2026-11-05")))
    precondition(!ledger.record(report: income(.cowork, "2026-11-04", "25.00"), now: beijingDay("2026-11-05")),
        "new mode cannot store a source day before it is settled")

    let source = ledger.sourceDayData(for: "2026-11-03")
    precondition(source.isComplete && source.coWorkCents == 10_000 && source.duoCents == 5_000,
        "the source adapter exposes both persisted app values in cents")
    precondition(ledger.sourceDayData(for: "2026-11-04").isComplete == false,
        "a source day without both reports stays pending")
    precondition(defaults.string(forKey: IncomeSavingsLedger.startDayKey) == "2026-11-04",
        "the legacy income start day is unchanged")
    precondition(ledger.savedCents(beforeSourceDay: "2026-11-03") == 0,
        "the new rule opening excludes its switch source day")
    precondition(ledger.savedCents(beforeSourceDay: "2026-11-04") == 0,
        "the new source day before the original legacy range is not added to its opening")
    precondition(ledger.fixedFundedCents(beforeSourceDay: "2026-11-03", budgetMonth: "2026-11") == 0,
        "legacy fixed opening excludes the switch source day")
    precondition(ledger.fixedFundedCents(beforeSourceDay: "2026-11-04", budgetMonth: "2026-11") == 0,
        "the new source day before the original legacy range is not added to its opening")

    precondition(ledger.sourceDayData(for: "2026-11-05") == IncomeSavingsSourceDay(coWorkCents: nil, duoCents: nil),
        "a local income period has no synthetic Hub report")
    let localIncomeTarget = try ledger.freezeFixedTargetForLocalIncome(
        forSourceDay: "2026-11-05",
        localIncomeCents: 10_000
    )
    precondition(localIncomeTarget == 425_000, "a source period with local income freezes the effective current target")
    precondition(ledger.sourceDayData(for: "2026-11-05") == IncomeSavingsSourceDay(coWorkCents: nil, duoCents: nil),
        "freezing a local income target does not create fake product entries")

    precondition(ledger.fixedTargetCents(forSourceDay: "2026-11-03") == 425_000)
    try ledger.setFixedFundingTarget(cents: 500_000, now: beijingDay("2026-11-05"))
    precondition(ledger.fixedTargetCents(forSourceDay: "2026-11-03") == 425_000,
        "an existing source day keeps its frozen target")
    precondition(ledger.fixedTargetCents(forSourceDay: "2026-11-05") == 425_000,
        "a local income source day keeps its frozen target after the monthly target changes")
    precondition(ledger.record(report: income(.cowork, "2026-11-04", "25.00"), now: beijingDay("2026-11-06")))
    precondition(ledger.fixedTargetCents(forSourceDay: "2026-11-04") == 500_000,
        "the next new source day freezes the edited target once it is settled")
    let firstReport = ledger.sourceDayData(for: "2026-11-04")
    precondition(firstReport.coWorkCents == 2_500 && firstReport.duoCents == nil,
        "one published amount is stored without saving a fake zero for the missing app")
    precondition(ledger.record(report: income(.duo, "2026-11-04", "5.00"), now: beijingDay("2026-11-06")))
    precondition(ledger.record(report: income(.duo, "2026-11-04", "5.00"), now: beijingDay("2026-11-06")))
    let bothReports = ledger.sourceDayData(for: "2026-11-04")
    precondition(bothReports.coWorkCents == 2_500 && bothReports.duoCents == 500,
        "backfill replaces the app's entry for the original day without doubling it")

    try ledger.setFixedFundingTarget(cents: 700_000, now: beijingDay("2026-12-01"))
    let crossMonthLocalTarget = try ledger.freezeFixedTargetForLocalIncome(
        forSourceDay: "2026-11-29",
        localIncomeCents: 12_000
    )
    precondition(crossMonthLocalTarget == 700_000,
        "a local income source day uses the target for its budget month across B-2")
    precondition(ledger.sourceDayData(for: "2026-11-29") == IncomeSavingsSourceDay(coWorkCents: nil, duoCents: nil),
        "cross-month local income stays separate from Hub product entries")
    precondition(ledger.record(report: income(.cowork, "2026-11-29", "10.00"), now: beijingDay("2026-12-01")))
    precondition(ledger.fixedTargetCents(forSourceDay: "2026-11-29") == 700_000,
        "source plus two days crosses into and freezes the next budget month's target")

    var stored = try JSONSerialization.jsonObject(with: Data(contentsOf: fileURL)) as! [String: Any]
    stored["fixedOpeningFundingCentsByMonth"] = ["2026-11": 40_333]
    try JSONSerialization.data(withJSONObject: stored).write(to: fileURL)
    let reopened = makeLedger(fileURL: fileURL, userDefaults: defaults, now: beijingDay("2026-12-01"))
    precondition(reopened.fixedFundedCents(beforeSourceDay: "2026-11-03", budgetMonth: "2026-11") == 40_333)
    precondition(reopened.fixedFundedCents(beforeSourceDay: "2026-11-03", budgetMonth: "2026-12") == 0)
    precondition(reopened.sourceDayData(for: "2026-11-03") == source)
    precondition(reopened.sourceDayData(for: "2026-11-04") == bothReports)

    // Refunds are exposed for the budget calculator, but deposits and fixed funding ignore them.
    precondition(source.refundCents == 0, "a source day read before any refund defaults to zero")
    let totalsBeforeRefund = (reopened.totalSavedCents, reopened.fixedFundedCents)
    let openingBeforeRefund = reopened.savedCents(beforeSourceDay: "2026-11-05")
    let fixedOpeningBeforeRefund = reopened.fixedFundedCents(beforeSourceDay: "2026-11-05", budgetMonth: "2026-11")
    precondition(reopened.recordRefund(report: refund(.cowork, "2026-11-03", "3.00"), now: beijingDay("2026-12-01")),
        "a published refund inside the source range is stored")
    let refundedSource = reopened.sourceDayData(for: "2026-11-03")
    precondition(refundedSource.coWorkRefundCents == 300 && refundedSource.duoRefundCents == 0)
    precondition(refundedSource.refundCents == 300)
    precondition(refundedSource.coWorkCents == source.coWorkCents && refundedSource.duoCents == source.duoCents,
        "a refund never creates or changes a stored proceeds amount")
    precondition(refundedSource.isComplete, "refunds do not change proceeds completeness")
    precondition(refundedSource != source, "the source adapter exposes the refund difference")
    precondition(reopened.totalSavedCents == totalsBeforeRefund.0 && reopened.fixedFundedCents == totalsBeforeRefund.1,
        "refunds stay out of the deposit and fixed-funding balances")
    precondition(reopened.savedCents(beforeSourceDay: "2026-11-05") == openingBeforeRefund
        && reopened.fixedFundedCents(beforeSourceDay: "2026-11-05", budgetMonth: "2026-11") == fixedOpeningBeforeRefund,
        "refunds do not disturb the legacy opening calculations")

    let historyNow = beijingDay("2026-11-25")
    reopened.setBudgetSourceStartDay("2026-10-30", now: historyNow)
    let historyDates = reopened.backfillDates(now: historyNow, includeHistory: true)
    precondition(historyDates.count > 8 && historyDates.contains("2026-10-30") && historyDates.contains("2026-11-02"))
    precondition(!historyDates.contains("2026-10-29") && !historyDates.contains("2026-11-24"))
    precondition(historyDates.contains("2026-11-03"), "historical refunds refresh even when proceeds are already cached")
    precondition(reopened.needsBudgetHistoryBackfill)
    precondition(reopened.record(report: income(.cowork, "2026-10-30", "80.00"), now: historyNow))
    precondition(reopened.record(report: income(.cowork, "2026-10-30", "80.00"), now: historyNow))
    precondition(reopened.sourceDayData(for: "2026-10-30").coWorkCents == 8_000)
    precondition(!reopened.record(report: income(.cowork, "2026-10-29", "80.00"), now: historyNow))
    reopened.finishBudgetHistoryBackfill()
    precondition(!reopened.needsBudgetHistoryBackfill)
    precondition(defaults.string(forKey: IncomeSavingsLedger.startDayKey) == "2026-11-04")
}

try await MainActor.run {
    try runIncomeBudgetLedgerAccessors()
}
print("Income budget ledger accessors passed.")
