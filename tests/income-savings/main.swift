import Foundation

/// Built with a neutral monthly fixed target chosen for the tests, so these fixtures
/// do not depend on BudgetConfiguration.
@MainActor
private func makeLedger(fileURL: URL? = nil, userDefaults: UserDefaults, now: Date) -> IncomeSavingsLedger {
    IncomeSavingsLedger(fileURL: fileURL, userDefaults: userDefaults, now: now, defaultFixedTargetCents: 425_000)
}
import CoreData

// Keep the model test independent of Keychain, the live catalog, and app storage wiring.
@MainActor
final class MobileSessionStore {
    static let shared = MobileSessionStore()
    var currentToken: String? { get throws { nil } }
    var deviceID: String { get throws { "00000000-0000-0000-0000-000000000000" } }
    func clear() throws {}
    func store(token: String, expiresAt: Date) throws {}
}

struct QianjiCategorySnapshot {
    static func decodeAndValidate(_ data: Data) throws -> Self { Self() }
}

enum QianjiCategoryCatalogError: Error {}

@MainActor
final class QianjiCategoryCatalog {
    static let shared = QianjiCategoryCatalog()
    func apply(snapshot: QianjiCategorySnapshot, context: NSManagedObjectContext) throws {}
}

@MainActor
struct TestDataContainer {
    let viewContext = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
}

@MainActor
final class DataController {
    static let shared = DataController()
    let container = TestDataContainer()
}

private func amount(_ value: String) -> Decimal {
    guard let decimal = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")) else {
        fatalError("bad test decimal")
    }
    return decimal
}

private func beijingDay(_ value: String) -> Date {
    let parts = value.split(separator: "-").compactMap { Int($0) }
    precondition(parts.count == 3)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))!
}

private func income(
    _ app: HubIncomeApp,
    _ dataDate: String,
    _ value: String,
    state: HubIncomeState = .reported
) -> HubIncomeReport {
    HubIncomeReport(
        app: app,
        reportDate: "2026-12-03",
        dataDate: dataDate,
        value: amount(value),
        display: nil,
        state: state
    )
}

/// A refund-only report: no proceeds card, so any ledger change can only come from the refund.
private func refund(
    _ app: HubIncomeApp,
    _ dataDate: String,
    _ value: String,
    state: HubIncomeState = .reported
) -> HubIncomeReport {
    HubIncomeReport(
        app: app,
        reportDate: "2026-12-03",
        dataDate: nil,
        value: nil,
        display: nil,
        state: .missing,
        refundValue: amount(value),
        refundState: state,
        refundDataDate: dataDate
    )
}

@MainActor
private func runIncomeSavingsTests() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let suite = "IncomeSavingsLedgerTests.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suite) else { fatalError("test defaults unavailable") }
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("2026-11-01", forKey: IncomeSavingsLedger.startDayKey)

    let fileURL = root.appendingPathComponent("IncomeSavingsLedger.json")
    let novemberFirst = beijingDay("2026-11-01")
    let ledger = makeLedger(fileURL: fileURL, userDefaults: defaults, now: novemberFirst)

    precondition(ledger.record(report: income(.cowork, "2026-11-01", "0.03"), now: novemberFirst))
    precondition(ledger.record(report: income(.duo, "2026-11-01", "0.03"), now: novemberFirst))
    precondition(ledger.totalSavedCents == 3, "3¢ + 3¢ should be combined before the 50% split")
    precondition(ledger.record(report: income(.cowork, "2026-11-01", "0.03"), now: novemberFirst))
    precondition(ledger.totalSavedCents == 3, "same app and dataDate must upsert, not duplicate")

    let novemberSecond = beijingDay("2026-11-02")
    precondition(ledger.record(report: income(.cowork, "2026-11-02", "1.01"), now: novemberSecond))
    precondition(ledger.record(report: income(.duo, "2026-11-02", "0.03"), now: novemberSecond))
    precondition(ledger.totalSavedCents == 55, "104 source cents should split to 52 cents")

    let missing = HubIncomeReport.missing(app: .cowork, reportDate: "2026-11-03")
    precondition(!ledger.record(report: missing, now: beijingDay("2026-11-03")))
    let pending = HubIncomeReport(
        app: .duo, reportDate: "2026-11-03", dataDate: "2026-11-03",
        value: nil, display: nil, state: .pending
    )
    precondition(!ledger.record(report: pending, now: beijingDay("2026-11-03")))
    precondition(ledger.totalSavedCents == 55, "missing or pending reports must not become zero-income entries")

    precondition(!ledger.record(report: income(.cowork, "2026-10-31", "100.00"), now: beijingDay("2026-11-04")))
    precondition(!ledger.record(report: income(.cowork, "2026-11-05", "100.00"), now: beijingDay("2026-11-04")))

    let decemberFirst = beijingDay("2026-12-01")
    precondition(ledger.record(report: income(.cowork, "2026-12-01", "1.99"), now: decemberFirst))
    precondition(ledger.record(report: income(.duo, "2026-12-01", "0.01"), now: decemberFirst))
    precondition(ledger.totalSavedCents == 155, "income continues across the month boundary")

    let decemberSecond = beijingDay("2026-12-02")
    precondition(ledger.record(report: income(.duo, "2026-12-02", "-0.51"), now: decemberSecond))
    precondition(ledger.totalSavedCents == 130, "negative net day reduces the existing savings balance")
    let decemberThird = beijingDay("2026-12-03")
    precondition(ledger.record(report: income(.cowork, "2026-12-03", "2.00"), now: decemberThird))
    precondition(ledger.totalSavedCents == 230)

    precondition(ledger.record(report: income(.cowork, "2026-11-01", "0.01"), now: decemberThird))
    precondition(ledger.totalSavedCents == 229, "a correction to an old source day recalculates the total")
    precondition(ledger.lastIncomeDay == "2026-12-03")
    precondition(ledger.pendingDaysCount > 0)

    let reopened = makeLedger(fileURL: fileURL, userDefaults: defaults, now: decemberThird)
    precondition(reopened.totalSavedCents == 229, "saved source-day entries survive reinitialization")
    let firstBatch = reopened.backfillDates(now: beijingDay("2026-12-10"))
    precondition(firstBatch.count == 8, "backfill is capped at eight dates")
    precondition(firstBatch.contains("2026-11-03"), "old missing dates are included in backfill")
    let reopenedAgain = makeLedger(fileURL: fileURL, userDefaults: defaults, now: beijingDay("2026-12-10"))
    let secondBatch = reopenedAgain.backfillDates(now: beijingDay("2026-12-10"))
    precondition(secondBatch.count == 8)
    precondition(!secondBatch.contains("2026-11-03"), "the old-day cursor advances and persists")
    precondition(secondBatch.contains("2026-11-08"))

    let sourceDateFixture = Data(
        #"{"app":"cowork","reportDate":"2026-11-04","cards":[{"id":"proceeds","value":1.25,"state":"reported","incomeDate":"2026-11-04","dataDate":"2026-11-03","asOf":"2026-11-04T01:00:00Z"}]}"#.utf8
    )
    let decoded = try HubIncomePayloadDecoder.decode(sourceDateFixture, for: .cowork)
    precondition(decoded.dataDate == "2026-11-03", "source dataDate wins over reportDate and refresh time")

    let noStartSuite = "IncomeSavingsLedgerNoStart.\(UUID().uuidString)"
    guard let noStartDefaults = UserDefaults(suiteName: noStartSuite) else { fatalError("test defaults unavailable") }
    defer { noStartDefaults.removePersistentDomain(forName: noStartSuite) }
    let noStart = makeLedger(
        fileURL: root.appendingPathComponent("NoStart.json"), userDefaults: noStartDefaults,
        now: beijingDay("2026-11-04")
    )
    precondition(noStart.error != nil, "missing start day is visible")
    noStartDefaults.set("2026-11-04", forKey: IncomeSavingsLedger.startDayKey)
    let stillPending = HubIncomeReport(
        app: .cowork, reportDate: "2026-11-04", dataDate: "2026-11-04",
        value: nil, display: nil, state: .pending
    )
    precondition(!noStart.record(report: stillPending, now: beijingDay("2026-11-04")))
    precondition(noStart.error == nil, "a valid start day clears only the stale configuration error")
    precondition(noStart.totalSavedCents == 0 && noStart.pendingDaysCount == 1)

    let floorLedger = makeLedger(
        fileURL: root.appendingPathComponent("Floor.json"), userDefaults: defaults,
        now: novemberFirst
    )
    precondition(floorLedger.record(report: income(.duo, "2026-11-01", "-5.01"), now: novemberFirst))
    precondition(floorLedger.totalSavedCents == 0, "negative income cannot push the account below zero")
    precondition(floorLedger.record(report: income(.cowork, "2026-11-02", "2.00"), now: beijingDay("2026-11-02")))
    precondition(floorLedger.totalSavedCents == 0, "later income first offsets the earlier source loss without inventing savings")

    let fixed = makeLedger(fileURL: root.appendingPathComponent("FixedFunding.json"), userDefaults: defaults, now: novemberFirst)
    precondition(fixed.record(report: income(.cowork, "2026-11-01", "200.00"), now: novemberFirst))
    precondition(fixed.record(report: income(.duo, "2026-11-01", "0.00"), now: novemberFirst))
    precondition(fixed.totalSavedCents == 10_000 && fixed.fixedFundedTodayCents == 10_000)
    precondition(fixed.fixedFundingTargetCents == 425_000 && fixed.fixedTargetMonthText == "12月")
    precondition(!fixed.fixedTodayPending)
    precondition(fixed.record(report: income(.cowork, "2026-11-02", "200.00"), now: novemberSecond))
    precondition(fixed.fixedFundedCents == 20_000, "100 yesterday plus 100 today gives 4250 / 200 progress")
    precondition(fixed.fixedFundedTodayCents == 10_000)
    precondition(fixed.record(report: income(.cowork, "2026-11-02", "200.00"), now: novemberSecond))
    precondition(fixed.fixedFundedCents == 20_000, "refreshing one source day never reserves twice")
    precondition(fixed.record(report: income(.cowork, "2026-11-01", "100.00"), now: novemberSecond))
    precondition(fixed.fixedFundedCents == 15_000, "income correction updates earlier reservation")
    fixed.refresh(now: decemberFirst)
    precondition(fixed.fixedFundedCents == 0 && fixed.fixedTargetMonthText == "1月", "new funding month targets the following month")
    fixed.refresh(now: novemberSecond)
    precondition(fixed.fixedFundedCents == 15_000, "previous funding month's source history was retained")

    let editableFixedURL = root.appendingPathComponent("EditableFixedFunding.json")
    let editableFixed = makeLedger(fileURL: editableFixedURL, userDefaults: defaults, now: novemberFirst)
    precondition(editableFixed.record(report: income(.cowork, "2026-11-01", "200.00"), now: novemberFirst))
    precondition(editableFixed.fixedFundedCents == 10_000)
    try editableFixed.setFixedFundingTarget(cents: 685_000, now: novemberFirst)
    precondition(editableFixed.fixedFundingTargetCents == 685_000)
    precondition(editableFixed.fixedFundedCents == 10_000 && editableFixed.fixedFundedTodayCents == 10_000,
        "changing the target must preserve an already reserved source day")
    precondition(editableFixed.totalSavedCents == 10_000, "changing the fixed target does not change the 50% savings balance")
    precondition(editableFixed.record(report: income(.duo, "2026-11-01", "100.00"), now: novemberFirst))
    precondition(editableFixed.fixedFundedCents == 14_167,
        "a second app report on the same source day keeps that day's original 4250 target")
    precondition(editableFixed.totalSavedCents == 15_000, "same-day app income still feeds the 50% savings calculation")

    precondition(editableFixed.record(report: income(.cowork, "2026-11-02", "500.00"), now: novemberSecond))
    precondition(editableFixed.fixedFundedCents == 37_001, "the next source day uses the updated monthly target")
    precondition(editableFixed.totalSavedCents == 40_000, "fixed funding remains separate from 50% savings")
    precondition(editableFixed.record(report: income(.cowork, "2026-11-02", "500.00"), now: novemberSecond))
    precondition(editableFixed.fixedFundedCents == 37_001 && editableFixed.totalSavedCents == 40_000,
        "repeated updates to one source day do not reserve twice")

    let editableReopened = makeLedger(fileURL: editableFixedURL, userDefaults: defaults, now: novemberSecond)
    precondition(editableReopened.fixedFundingTargetCents == 685_000 && editableReopened.fixedFundedCents == 37_001,
        "the target history and existing reservations survive restart")
    editableReopened.refresh(now: decemberFirst)
    precondition(editableReopened.fixedFundingTargetCents == 685_000,
        "the latest target carries forward to a new month")
    precondition(editableReopened.record(report: income(.cowork, "2026-12-01", "1000.00"), now: decemberFirst))
    precondition(editableReopened.fixedFundedCents == 22_097, "December uses its 6850 target spread over 31 days")

    try editableReopened.setFixedFundingTarget(cents: 10_000, now: decemberFirst)
    precondition(editableReopened.fixedFundedCents == 22_097,
        "a lower target does not erase previously reserved money")
    precondition(editableReopened.record(report: income(.cowork, "2026-12-02", "1000.00"), now: beijingDay("2026-12-02")))
    precondition(editableReopened.fixedFundedCents == 22_097,
        "new reservations stop when previous funding already exceeds the lower target")
    precondition(editableReopened.record(report: income(.cowork, "2026-12-01", "200.00"), now: beijingDay("2026-12-02")))
    precondition(editableReopened.fixedFundedCents == 10_000,
        "a corrected source day recalculates against its frozen 6850 target")
    precondition(editableReopened.record(report: income(.cowork, "2026-12-01", "200.00"), now: beijingDay("2026-12-02")))
    precondition(editableReopened.fixedFundedCents == 10_000, "corrected reports still upsert once")
    let editableReopenedAgain = makeLedger(fileURL: editableFixedURL, userDefaults: defaults, now: beijingDay("2026-12-02"))
    precondition(editableReopenedAgain.fixedFundingTargetCents == 10_000 && editableReopenedAgain.fixedFundedCents == 10_000,
        "the edited lower target also survives restart")
    editableReopenedAgain.refresh(now: beijingDay("2027-01-01"))
    precondition(editableReopenedAgain.fixedFundingTargetCents == 10_000,
        "a target change continues into every later month")

    let legacyFixedURL = root.appendingPathComponent("LegacyFixedFunding.json")
    let legacyBytes = Data(#"{"version":1,"entries":[{"app":"cowork","dataDate":"2026-11-01","amountCents":20000}],"backfillCursorDay":null}"#.utf8)
    try legacyBytes.write(to: legacyFixedURL)
    let legacyFixed = makeLedger(fileURL: legacyFixedURL, userDefaults: defaults, now: novemberFirst)
    precondition(legacyFixed.fixedFundingTargetCents == 425_000 && legacyFixed.fixedFundedCents == 10_000,
        "caches without target history retain the original 4250 target and source entries")
    try legacyFixed.setFixedFundingTarget(cents: 685_000, now: novemberFirst)
    precondition(legacyFixed.fixedFundedCents == 10_000,
        "changing a migrated cache preserves its prior reserved days")

    let lateFixedURL = root.appendingPathComponent("LateFixedFunding.json")
    let lateFixed = makeLedger(fileURL: lateFixedURL, userDefaults: defaults, now: novemberFirst)
    try lateFixed.setFixedFundingTarget(cents: 685_000, now: novemberFirst)
    try lateFixed.setFixedFundingTarget(cents: 10_000, now: decemberFirst)
    precondition(lateFixed.fixedFundingTargetCents == 10_000)
    precondition(lateFixed.record(report: income(.cowork, "2026-11-02", "1000.00"), now: beijingDay("2026-12-02")))
    lateFixed.refresh(now: beijingDay("2026-11-02"))
    precondition(lateFixed.fixedFundedCents == 22_834,
        "a first November source day backfilled in December uses November's 6850 goal")

    let fullFixed = makeLedger(fileURL: root.appendingPathComponent("FullFixed.json"), userDefaults: defaults, now: novemberFirst)
    for day in 1...30 {
        let key = String(format: "2026-11-%02d", day)
        precondition(fullFixed.record(report: income(.cowork, key, "1000.00"), now: beijingDay(key)))
    }
    precondition(fullFixed.fixedFundedCents == 425_000, "daily rounding totals the exact monthly target")
    precondition(fullFixed.totalSavedCents == 1_500_000, "fixed reservation does not consume the 50% savings account")

    let corruptURL = root.appendingPathComponent("Corrupt.json")
    let corruptBytes = Data("not a valid ledger".utf8)
    try corruptBytes.write(to: corruptURL)
    let corrupt = makeLedger(fileURL: corruptURL, userDefaults: defaults, now: decemberThird)
    precondition(corrupt.error != nil)
    _ = corrupt.record(report: income(.cowork, "2026-12-03", "50.00"), now: decemberThird)
    let preservedCorruptBytes = try Data(contentsOf: corruptURL)
    precondition(preservedCorruptBytes == corruptBytes, "corrupt cache must never be overwritten")

    // App Store refunds: persisted per app and source day, excluded from deposit and fixed math.
    let refundURL = root.appendingPathComponent("Refunds.json")
    let refundLedger = makeLedger(fileURL: refundURL, userDefaults: defaults, now: novemberFirst)
    precondition(refundLedger.record(report: income(.cowork, "2026-11-01", "0.10"), now: novemberFirst))
    precondition(refundLedger.revision == 1, "a stored proceeds entry bumps the revision")
    let savingsBeforeRefund = refundLedger.totalSavedCents
    let fixedBeforeRefund = refundLedger.fixedFundedCents
    let revisionBeforeRefund = refundLedger.revision
    precondition(refundLedger.recordRefund(report: refund(.cowork, "2026-11-01", "0.25"), now: novemberFirst))
    precondition(refundLedger.revision == revisionBeforeRefund + 1, "a stored refund bumps the revision")
    let firstRefundDay = refundLedger.sourceDayData(for: "2026-11-01")
    precondition(firstRefundDay.coWorkRefundCents == 25 && firstRefundDay.duoRefundCents == 0)
    precondition(firstRefundDay.refundCents == 25)
    precondition(firstRefundDay.coWorkCents == 10, "a refund must not create or change a proceeds entry")
    precondition(firstRefundDay.duoCents == nil)
    precondition(!firstRefundDay.isComplete, "a refund alone does not complete a source day")
    precondition(refundLedger.totalSavedCents == savingsBeforeRefund && refundLedger.fixedFundedCents == fixedBeforeRefund,
        "refunds stay out of the deposit and fixed-funding balances")

    precondition(refundLedger.recordRefund(report: refund(.cowork, "2026-11-01", "0.00"), now: novemberFirst),
        "a zero refund is a valid correction and is persisted")
    let clearedRefundDay = refundLedger.sourceDayData(for: "2026-11-01")
    precondition(clearedRefundDay.coWorkRefundCents == 0, "a zero refund replaces an earlier positive value")
    precondition(clearedRefundDay.refundCents == 0)

    let revisionBeforeIgnored = refundLedger.revision
    precondition(!refundLedger.recordRefund(report: refund(.duo, "2026-11-01", "0.75", state: .pending), now: novemberFirst),
        "a pending refund report is ignored")
    precondition(!refundLedger.recordRefund(report: refund(.duo, "2026-11-01", "0.75", state: .failed), now: novemberFirst),
        "a failed refund report is ignored")
    precondition(refundLedger.revision == revisionBeforeIgnored, "ignored refund reports do not bump the revision")
    precondition(refundLedger.sourceDayData(for: "2026-11-01").duoRefundCents == 0)

    precondition(!refundLedger.recordRefund(report: refund(.cowork, "2026-10-31", "0.10"), now: beijingDay("2026-11-04")),
        "a refund before the start day is rejected")
    precondition(!refundLedger.recordRefund(report: refund(.cowork, "2026-11-05", "0.10"), now: beijingDay("2026-11-04")),
        "a refund after today is rejected")
    precondition(!refundLedger.recordRefund(report: refund(.cowork, "2026-11-31", "0.10"), now: beijingDay("2026-11-04")),
        "an impossible calendar day is rejected")

    precondition(refundLedger.recordRefund(report: refund(.duo, "2026-11-01", "0.05"), now: novemberFirst))
    let bytesBeforeNegativeRefund = try Data(contentsOf: refundURL)
    precondition(!refundLedger.recordRefund(report: refund(.duo, "2026-11-01", "-0.10"), now: novemberFirst),
        "a negative refund is rejected")
    precondition(refundLedger.sourceDayData(for: "2026-11-01").duoRefundCents == 5,
        "a rejected refund leaves the stored value intact")
    let bytesAfterNegativeRefund = try Data(contentsOf: refundURL)
    precondition(bytesAfterNegativeRefund == bytesBeforeNegativeRefund,
        "a rejected refund never rewrites the cache")

    precondition(refundLedger.recordRefund(report: refund(.cowork, "2026-11-02", "1.50"), now: beijingDay("2026-11-02")),
        "a refund is stored for a source day that has no proceeds entry")
    let refundReopened = makeLedger(fileURL: refundURL, userDefaults: defaults, now: beijingDay("2026-11-02"))
    precondition(refundReopened.error == nil)
    let reopenedFirstRefundDay = refundReopened.sourceDayData(for: "2026-11-01")
    precondition(reopenedFirstRefundDay.coWorkRefundCents == 0 && reopenedFirstRefundDay.duoRefundCents == 5,
        "refund entries survive reopening the ledger, including a stored zero correction")
    let reopenedSecondRefundDay = refundReopened.sourceDayData(for: "2026-11-02")
    precondition(reopenedSecondRefundDay.coWorkRefundCents == 150 && reopenedSecondRefundDay.coWorkCents == nil)
    precondition(reopenedSecondRefundDay.refundCents == 150)

    let revisionBeforeTargetChange = refundReopened.revision
    try refundReopened.setFixedFundingTarget(cents: 400_000, now: novemberFirst)
    precondition(refundReopened.revision == revisionBeforeTargetChange + 1, "a target change bumps the revision")

    // A cache written before refunds existed must decode with refunds defaulting to zero.
    let legacyRefundURL = root.appendingPathComponent("LegacyWithoutRefunds.json")
    let legacyRefundBytes = Data(
        #"{"version":1,"entries":[{"app":"cowork","dataDate":"2026-11-01","amountCents":20000}],"backfillCursorDay":null}"#.utf8
    )
    try legacyRefundBytes.write(to: legacyRefundURL)
    let legacyRefund = makeLedger(fileURL: legacyRefundURL, userDefaults: defaults, now: novemberFirst)
    precondition(legacyRefund.error == nil, "an old cache without refundEntries still loads")
    let legacyRefundDay = legacyRefund.sourceDayData(for: "2026-11-01")
    precondition(legacyRefundDay == IncomeSavingsSourceDay(coWorkCents: 20_000, duoCents: nil),
        "an old cache has no refunds, so both refund amounts default to zero")
    precondition(legacyRefundDay.refundCents == 0)
    precondition(legacyRefund.recordRefund(report: refund(.duo, "2026-11-01", "0.07"), now: novemberFirst))
    let migratedRefund = makeLedger(fileURL: legacyRefundURL, userDefaults: defaults, now: novemberFirst)
    precondition(migratedRefund.sourceDayData(for: "2026-11-01").duoRefundCents == 7,
        "recording a refund on an old cache adds the field while version stays 1")

    let invalidRefundCaches: [(name: String, json: String)] = [
        ("NegativeRefund", #"{"version":1,"entries":[],"backfillCursorDay":null,"refundEntries":[{"app":"cowork","dataDate":"2026-11-01","amountCents":-1}]}"#),
        ("UnknownAppRefund", #"{"version":1,"entries":[],"backfillCursorDay":null,"refundEntries":[{"app":"unknown","dataDate":"2026-11-01","amountCents":1}]}"#),
        ("ImpossibleDayRefund", #"{"version":1,"entries":[],"backfillCursorDay":null,"refundEntries":[{"app":"cowork","dataDate":"2026-11-31","amountCents":1}]}"#),
        ("DuplicateRefund", #"{"version":1,"entries":[],"backfillCursorDay":null,"refundEntries":[{"app":"cowork","dataDate":"2026-11-01","amountCents":1},{"app":"cowork","dataDate":"2026-11-01","amountCents":2}]}"#),
    ]
    for fixture in invalidRefundCaches {
        let url = root.appendingPathComponent("\(fixture.name).json")
        let bytes = Data(fixture.json.utf8)
        try bytes.write(to: url)
        let invalidLedger = makeLedger(fileURL: url, userDefaults: defaults, now: novemberFirst)
        precondition(invalidLedger.error != nil, "invalid refund cache \(fixture.name) must be rejected")
        _ = invalidLedger.recordRefund(report: refund(.cowork, "2026-11-01", "0.10"), now: novemberFirst)
        let bytesAfterRejectedRecord = try Data(contentsOf: url)
        precondition(bytesAfterRejectedRecord == bytes,
            "invalid refund cache \(fixture.name) must never be overwritten")
    }
}

try await MainActor.run {
    try runIncomeSavingsTests()
}
print("Income savings ledger fixtures passed.")
