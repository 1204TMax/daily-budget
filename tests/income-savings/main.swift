import Foundation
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
    let ledger = IncomeSavingsLedger(fileURL: fileURL, userDefaults: defaults, now: novemberFirst)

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

    let reopened = IncomeSavingsLedger(fileURL: fileURL, userDefaults: defaults, now: decemberThird)
    precondition(reopened.totalSavedCents == 229, "saved source-day entries survive reinitialization")
    let firstBatch = reopened.backfillDates(now: beijingDay("2026-12-10"))
    precondition(firstBatch.count == 8, "backfill is capped at eight dates")
    precondition(firstBatch.contains("2026-11-03"), "old missing dates are included in backfill")
    let reopenedAgain = IncomeSavingsLedger(fileURL: fileURL, userDefaults: defaults, now: beijingDay("2026-12-10"))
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
    let noStart = IncomeSavingsLedger(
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

    let floorLedger = IncomeSavingsLedger(
        fileURL: root.appendingPathComponent("Floor.json"), userDefaults: defaults,
        now: novemberFirst
    )
    precondition(floorLedger.record(report: income(.duo, "2026-11-01", "-5.01"), now: novemberFirst))
    precondition(floorLedger.totalSavedCents == 0, "negative income cannot push the account below zero")
    precondition(floorLedger.record(report: income(.cowork, "2026-11-02", "2.00"), now: beijingDay("2026-11-02")))
    precondition(floorLedger.totalSavedCents == 0, "later income first offsets the earlier source loss without inventing savings")

    let fixed = IncomeSavingsLedger(fileURL: root.appendingPathComponent("FixedFunding.json"), userDefaults: defaults, now: novemberFirst)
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

    let fullFixed = IncomeSavingsLedger(fileURL: root.appendingPathComponent("FullFixed.json"), userDefaults: defaults, now: novemberFirst)
    for day in 1...30 {
        let key = String(format: "2026-11-%02d", day)
        precondition(fullFixed.record(report: income(.cowork, key, "1000.00"), now: beijingDay(key)))
    }
    precondition(fullFixed.fixedFundedCents == 425_000, "daily rounding totals the exact monthly target")
    precondition(fullFixed.totalSavedCents == 1_500_000, "fixed reservation does not consume the 50% savings account")

    let corruptURL = root.appendingPathComponent("Corrupt.json")
    let corruptBytes = Data("not a valid ledger".utf8)
    try corruptBytes.write(to: corruptURL)
    let corrupt = IncomeSavingsLedger(fileURL: corruptURL, userDefaults: defaults, now: decemberThird)
    precondition(corrupt.error != nil)
    _ = corrupt.record(report: income(.cowork, "2026-12-03", "50.00"), now: decemberThird)
    let preservedCorruptBytes = try Data(contentsOf: corruptURL)
    precondition(preservedCorruptBytes == corruptBytes, "corrupt cache must never be overwritten")
}

try await MainActor.run {
    try runIncomeSavingsTests()
}
print("Income savings ledger fixtures passed.")
