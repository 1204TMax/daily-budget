import Foundation

let pendingFixture = Data(
    #"{"app":"duo","reportDate":"2026-11-04","cards":[{"id":"proceeds","value":null,"display":"待更新","state":"pending","incomeDate":"2026-11-04","dataDate":"2026-11-04","asOf":null}]}"#.utf8
)
let pending = try HubIncomePayloadDecoder.decode(pendingFixture, for: .duo)
precondition(pending.state == .pending)
precondition(pending.value == nil)
precondition(pending.amountText == "待更新")
precondition(pending.dataDate == "2026-11-04")

let pendingDay = HubIncomeDaySnapshot(day: "2026-11-04", reports: [
    .cowork: HubIncomeReport(
        app: .cowork,
        reportDate: "2026-11-04",
        dataDate: "2026-11-04",
        value: Decimal(string: "12.34"),
        display: "¥12.34",
        state: .reported
    ),
    .duo: pending,
])
precondition(pendingDay.hasPublishedIncome)
precondition(!pendingDay.isComplete)
precondition(pendingDay.totalCents == 1_234,
    "a pending app does not hide the other same-day published amount")

let zeroFixture = Data(
    #"{"app":"cowork","reportDate":"2026-11-04","cards":[{"id":"proceeds","value":0,"display":"¥0","state":"reported","incomeDate":"2026-11-03","dataDate":"2026-11-03","asOf":"2026-11-03T00:00:00Z"}]}"#.utf8
)
let zero = try HubIncomePayloadDecoder.decode(zeroFixture, for: .cowork)
precondition(zero.state == .reported)
precondition(zero.value == Decimal.zero)
precondition(zero.amountText == "¥0")
precondition(zero.amountWithoutCurrencySymbolText == "0.00")
precondition(zero.dataDate == "2026-11-03")

let wrongSourceDay = HubIncomeDaySnapshot(day: "2026-11-04", reports: [
    .cowork: HubIncomeReport(
        app: .cowork,
        reportDate: "2026-11-04",
        dataDate: "2026-11-03",
        value: Decimal(string: "80.00"),
        display: "¥80",
        state: .reported
    ),
    .duo: HubIncomeReport(
        app: .duo,
        reportDate: "2026-11-04",
        dataDate: "2026-11-04",
        value: Decimal(string: "2.50"),
        display: "¥2.50",
        state: .reported
    ),
])
precondition(!wrongSourceDay.isComplete)
precondition(wrongSourceDay.hasPublishedIncome)
precondition(wrongSourceDay.totalCents == 250,
    "a report for another source date is excluded from this day's subtotal")

let reportedZeros = HubIncomeDaySnapshot(day: "2026-11-04", reports: [
    .cowork: HubIncomeReport(
        app: .cowork,
        reportDate: "2026-11-04",
        dataDate: "2026-11-04",
        value: Decimal.zero,
        display: "¥0",
        state: .reported
    ),
    .duo: HubIncomeReport(
        app: .duo,
        reportDate: "2026-11-04",
        dataDate: "2026-11-04",
        value: Decimal.zero,
        display: "¥0",
        state: .reported
    ),
])
precondition(reportedZeros.hasPublishedIncome)
precondition(reportedZeros.isComplete)
precondition(reportedZeros.totalCents == 0)

let preciseDay = HubIncomeDaySnapshot(day: "2026-11-04", reports: [
    .cowork: HubIncomeReport(
        app: .cowork,
        reportDate: "2026-11-04",
        dataDate: "2026-11-04",
        value: Decimal(string: "1.005"),
        display: nil,
        state: .reported
    ),
    .duo: HubIncomeReport(
        app: .duo,
        reportDate: "2026-11-04",
        dataDate: "2026-11-04",
        value: Decimal(string: "0.23"),
        display: nil,
        state: .reported
    ),
])
precondition(preciseDay.isComplete)
precondition(preciseDay.totalCents == 124)

let updatedPartialDay = HubIncomeDaySnapshot(day: "2026-11-04", reports: [
    .cowork: HubIncomeReport(
        app: .cowork,
        reportDate: "2026-11-04",
        dataDate: "2026-11-04",
        value: Decimal(string: "12.34"),
        display: "¥12.34",
        state: .reported
    ),
    .duo: HubIncomeReport(
        app: .duo,
        reportDate: "2026-11-04",
        dataDate: "2026-11-04",
        value: Decimal(string: "0.25"),
        display: "¥0.25",
        state: .reported
    ),
])
precondition(updatedPartialDay.isComplete)
precondition(updatedPartialDay.totalCents == 1_259,
    "a later same-day amount updates the subtotal")

do {
    _ = try HubIncomePayloadDecoder.decode(zeroFixture, for: .cowork, requestedDay: "2026-11-05")
    preconditionFailure("An exact-day request must reject a different reportDate.")
} catch HubIncomeDecodeError.reportDateMismatch {
    // Expected: the report selected by the server must match the requested day.
}

let missingFixture = Data(
    #"{"app":"duo","reportDate":"2026-11-04","cards":[]}"#.utf8
)
let missing = try HubIncomePayloadDecoder.decode(missingFixture, for: .duo)
precondition(missing.state == .missing)
precondition(missing.value == nil)
precondition(missing.amountText == "暂无数据")

let missingDay = HubIncomeDaySnapshot(day: "2026-11-04", reports: [
    .cowork: missing,
    .duo: pending,
])
precondition(!missingDay.hasPublishedIncome)
precondition(!missingDay.isComplete)
precondition(missingDay.totalCents == 0,
    "when no same-day amount is published, the numeric subtotal is zero")

print("Hub income date and amount fixtures passed.")
