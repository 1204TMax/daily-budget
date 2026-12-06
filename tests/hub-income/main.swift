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
precondition(missing.refundState == .missing)
precondition(missing.refundValue == nil)
precondition(missing.refundDataDate == nil)
precondition(missing.refundCents == nil)

let missingDay = HubIncomeDaySnapshot(day: "2026-11-04", reports: [
    .cowork: missing,
    .duo: pending,
])
precondition(!missingDay.hasPublishedIncome)
precondition(!missingDay.isComplete)
precondition(missingDay.totalCents == 0,
    "when no same-day amount is published, the numeric subtotal is zero")
precondition(missingDay.totalRefundCents == 0)

// MARK: - App Store refunds

let refundFixture = Data(
    #"{"app":"cowork","reportDate":"2026-11-04","cards":[{"id":"proceeds","value":12.34,"display":"¥12.34","state":"reported","incomeDate":"2026-11-04","dataDate":"2026-11-04","asOf":"2026-11-04T01:00:00Z"},{"id":"refunds","value":3.50,"display":"¥3.50","state":"reported","refundDate":"2026-11-04","dataDate":"2026-11-04"}]}"#.utf8
)
let refunded = try HubIncomePayloadDecoder.decode(refundFixture, for: .cowork)
precondition(refunded.state == .reported, "a refunds card does not disturb the proceeds state")
precondition(refunded.value == Decimal(string: "12.34"))
precondition(refunded.dataDate == "2026-11-04", "proceeds keep their own source day")
precondition(refunded.refundState == .reported)
precondition(refunded.refundValue == Decimal(string: "3.50"))
precondition(refunded.refundDataDate == "2026-11-04")
precondition(refunded.refundCents == 350)

let refundedDay = HubIncomeDaySnapshot(day: "2026-11-04", reports: [.cowork: refunded])
precondition(refundedDay.totalCents == 1_234, "refunds never join the net proceeds subtotal")
precondition(refundedDay.totalRefundCents == 350)

let pendingRefundFixture = Data(
    #"{"app":"duo","reportDate":"2026-11-04","cards":[{"id":"proceeds","value":8.00,"display":"¥8","state":"reported","incomeDate":"2026-11-04","dataDate":"2026-11-04"},{"id":"refunds","value":null,"display":"待更新","state":"pending","dataDate":"2026-11-04"}]}"#.utf8
)
let pendingRefund = try HubIncomePayloadDecoder.decode(pendingRefundFixture, for: .duo)
precondition(pendingRefund.state == .reported, "pending refunds do not block the published proceeds")
precondition(pendingRefund.value == Decimal(string: "8.00"))
precondition(pendingRefund.refundState == .pending)
precondition(pendingRefund.refundValue == nil)
precondition(pendingRefund.refundCents == nil)

// Duo hides its refunds card, so an absent card must read as "no refund".
let proceedsOnlyFixture = Data(
    #"{"app":"duo","reportDate":"2026-11-04","cards":[{"id":"proceeds","value":2.50,"display":"¥2.50","state":"reported","incomeDate":"2026-11-04","dataDate":"2026-11-04"}]}"#.utf8
)
let proceedsOnly = try HubIncomePayloadDecoder.decode(proceedsOnlyFixture, for: .duo)
precondition(proceedsOnly.state == .reported)
precondition(proceedsOnly.value == Decimal(string: "2.50"))
precondition(proceedsOnly.refundState == .missing)
precondition(proceedsOnly.refundValue == nil)
precondition(proceedsOnly.refundDataDate == nil)
precondition(proceedsOnly.refundCents == nil)

let zeroRefundFixture = Data(
    #"{"app":"cowork","reportDate":"2026-11-04","cards":[{"id":"proceeds","value":1.00,"display":"¥1","state":"reported","dataDate":"2026-11-04"},{"id":"refunds","value":0,"display":"¥0","state":"reported","dataDate":"2026-11-04"}]}"#.utf8
)
let zeroRefund = try HubIncomePayloadDecoder.decode(zeroRefundFixture, for: .cowork)
precondition(zeroRefund.refundState == .reported, "a published zero is a real refund report")
precondition(zeroRefund.refundValue == Decimal.zero)
precondition(zeroRefund.refundCents == 0)

let refundWithoutAmountFixture = Data(
    #"{"app":"cowork","reportDate":"2026-11-04","cards":[{"id":"refunds","value":null,"display":null,"state":"reported","dataDate":"2026-11-04"}]}"#.utf8
)
let refundWithoutAmount = try HubIncomePayloadDecoder.decode(refundWithoutAmountFixture, for: .cowork)
precondition(refundWithoutAmount.refundState == .missing, "a reported refund without an amount is not a refund")
precondition(refundWithoutAmount.refundCents == nil)

// The refund keeps its own source day even when Apple settles it later than the proceeds.
let splitDateRefundFixture = Data(
    #"{"app":"cowork","reportDate":"2026-11-04","cards":[{"id":"proceeds","value":10.00,"display":"¥10","state":"reported","dataDate":"2026-11-03"},{"id":"refunds","value":2.00,"display":"¥2","state":"reported","dataDate":"2026-11-04"}]}"#.utf8
)
let splitDateRefund = try HubIncomePayloadDecoder.decode(splitDateRefundFixture, for: .cowork)
precondition(splitDateRefund.dataDate == "2026-11-03")
precondition(splitDateRefund.refundDataDate == "2026-11-04", "the refund date is independent of the proceeds date")
precondition(splitDateRefund.refundCents == 200)
let proceedsDay = HubIncomeDaySnapshot(day: "2026-11-03", reports: [.cowork: splitDateRefund])
precondition(proceedsDay.totalCents == 1_000)
precondition(proceedsDay.totalRefundCents == 0, "a refund from another source day is not charged to this day")
let refundDay = HubIncomeDaySnapshot(day: "2026-11-04", reports: [.cowork: splitDateRefund])
precondition(refundDay.totalCents == 0)
precondition(refundDay.totalRefundCents == 200, "the refund is charged to its own source day")

// A refund-only response still reaches the app so the refund can be persisted.
let refundOnlyFixture = Data(
    #"{"app":"cowork","reportDate":"2026-11-04","cards":[{"id":"refunds","value":4.20,"display":"¥4.20","state":"reported","dataDate":"2026-11-04"}]}"#.utf8
)
let refundOnly = try HubIncomePayloadDecoder.decode(refundOnlyFixture, for: .cowork)
precondition(refundOnly.state == .missing, "no proceeds card keeps the proceeds unknown")
precondition(refundOnly.value == nil)
precondition(refundOnly.dataDate == nil)
precondition(refundOnly.refundState == .reported)
precondition(refundOnly.refundValue == Decimal(string: "4.20"))
precondition(refundOnly.refundDataDate == "2026-11-04")
precondition(refundOnly.refundCents == 420)

// An impossible calendar day is kept as reported text but never becomes cents.
let impossibleRefundDayFixture = Data(
    #"{"app":"cowork","reportDate":"2026-11-04","cards":[{"id":"refunds","value":1.00,"display":"¥1","state":"reported","dataDate":"2026-11-31"}]}"#.utf8
)
let impossibleRefundDay = try HubIncomePayloadDecoder.decode(impossibleRefundDayFixture, for: .cowork)
precondition(impossibleRefundDay.refundDataDate == "2026-11-31")
precondition(impossibleRefundDay.refundCents == nil, "an impossible refund day never becomes cents")

print("Hub income date and amount fixtures passed.")
