import Foundation

let pendingFixture = Data(
    #"{"app":"duo","reportDate":"2026-11-04","cards":[{"id":"proceeds","value":null,"display":"待更新","state":"pending","incomeDate":"2026-11-04","dataDate":"2026-11-04","asOf":null}]}"#.utf8
)
let pending = try HubIncomePayloadDecoder.decode(pendingFixture, for: .duo)
precondition(pending.state == .pending)
precondition(pending.value == nil)
precondition(pending.amountText == "待更新")
precondition(pending.dataDate == "2026-11-04")

let zeroFixture = Data(
    #"{"app":"cowork","reportDate":"2026-11-04","cards":[{"id":"proceeds","value":0,"display":"¥0","state":"reported","incomeDate":"2026-11-03","dataDate":"2026-11-03","asOf":"2026-11-03T00:00:00Z"}]}"#.utf8
)
let zero = try HubIncomePayloadDecoder.decode(zeroFixture, for: .cowork)
precondition(zero.state == .reported)
precondition(zero.value == Decimal.zero)
precondition(zero.amountText == "¥0")
precondition(zero.dataDate == "2026-11-03")

let missingFixture = Data(
    #"{"app":"duo","reportDate":"2026-11-04","cards":[]}"#.utf8
)
let missing = try HubIncomePayloadDecoder.decode(missingFixture, for: .duo)
precondition(missing.state == .missing)
precondition(missing.value == nil)
precondition(missing.amountText == "暂无数据")

print("Hub income decoder fixtures passed.")
