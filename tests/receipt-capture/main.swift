import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fatalError(message) }
}

let orderNumber = "ALI202611040001"
let firstScreenshotText = """
支付宝
支付成功
交易单号：\(orderNumber)
金额 ¥25.00
"""
let secondScreenshotText = """
支付宝
支付成功
10:42  电量 83%
交易单号：\(orderNumber)
金额 ¥25.00
"""
let anotherOrderText = """
支付宝
支付成功
交易单号：ALI202611040002
金额 ¥25.00
"""

let first = ReceiptCaptureModel.deduplicationKey(
    pixelCaptureID: String(repeating: "a", count: 64),
    ocrText: firstScreenshotText
)
let recaptured = ReceiptCaptureModel.deduplicationKey(
    pixelCaptureID: String(repeating: "b", count: 64),
    ocrText: secondScreenshotText
)
let differentOrderSameAmount = ReceiptCaptureModel.deduplicationKey(
    pixelCaptureID: String(repeating: "c", count: 64),
    ocrText: anotherOrderText
)

expect(first.usesBusinessReference, "Expected a labeled payment reference to enable business deduplication.")
expect(first.identifier == recaptured.identifier, "A changed screenshot of the same labeled payment must share its deduplication key.")
expect(first.identifier != differentOrderSameAmount.identifier, "Different orders with the same amount must remain separate.")
expect(first.identifier.count == 64, "Only a fixed-length hash may leave the in-memory reference parser.")
expect(!first.identifier.contains(orderNumber), "The original payment number must not appear in the stored key.")

let noLabeledReference = ReceiptCaptureModel.deduplicationKey(
    pixelCaptureID: String(repeating: "d", count: 64),
    ocrText: "支付宝\n支付成功\n金额 ¥25.00\n2026-11-04 10:42"
)
expect(!noLabeledReference.usesBusinessReference, "Unlabeled screen numbers must not be treated as a payment reference.")
expect(noLabeledReference.identifier == String(repeating: "d", count: 64), "Without a labeled reference, deduplication must fall back to the pixel hash.")

let firstTransactionID = ReceiptCaptureModel.transactionID(deduplicationID: first.identifier)
let recapturedTransactionID = ReceiptCaptureModel.transactionID(deduplicationID: recaptured.identifier)
expect(firstTransactionID != nil && firstTransactionID == recapturedTransactionID, "The same payment reference must produce a deterministic local transaction ID.")

print("Receipt capture model fixtures passed.")
