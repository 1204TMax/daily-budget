import CryptoKit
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

let pixelCaptureID = ReceiptCaptureModel.captureID(normalizedPixels: Data("fixture pixels".utf8))
let imageRequestID = ReceiptCaptureModel.imageRequestID(pixelCaptureID: pixelCaptureID)
expect(imageRequestID.count == 64, "The vision request ID must remain a fixed-length hash.")
expect(imageRequestID != pixelCaptureID, "Vision cache IDs must not collide with legacy OCR pixel IDs.")
expect(imageRequestID == ReceiptCaptureModel.imageRequestID(pixelCaptureID: pixelCaptureID), "Vision request IDs must be stable for retries.")
var legacyRequestIdentity = Data("com.example.personalbudget.receipt-image-request.v1\u{0}".utf8)
legacyRequestIdentity.append(Data(pixelCaptureID.utf8))
let legacyRequestID = SHA256.hash(data: legacyRequestIdentity).map { String(format: "%02x", $0) }.joined()
expect(imageRequestID != legacyRequestID, "Image recognition requests must use a new cache namespace.")

let requestPayload = try JSONEncoder().encode(ReceiptRecognizeRequest(
    imageDataUrl: "data:image/jpeg;base64,Zm9v",
    captureId: imageRequestID,
    bookId: "1",
    capturedAt: "2026-11-05T01:00:00.000Z",
    supportsIncome: true
))
let requestObject = try JSONSerialization.jsonObject(with: requestPayload) as! [String: Any]
expect(requestObject["imageDataUrl"] as? String == "data:image/jpeg;base64,Zm9v", "The wire request must contain the full image data URL.")
expect(requestObject["captureId"] as? String == imageRequestID, "The wire request must contain the mode-specific cache ID.")
expect(requestObject["supportsIncome"] as? Bool == true, "The wire request must enable income recognition.")
expect(requestObject["ocrText"] == nil, "The wire request must not send OCR as the model input.")

let visionJSON = #"{"requestId":"vision-test-1","captureId":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","status":"ready","amountCents":1230,"categoryId":"5","bookId":"1","merchant":"星巴克","note":"购买咖啡","occurredAt":"2026-11-04T10:20:00","dateSource":"vision","model":"deepseek-flash","inputMode":"image","transactionType":"income"}"#
let visionResponse = try JSONDecoder().decode(ReceiptRecognizeResponse.self, from: Data(visionJSON.utf8))
let captureDate = ISO8601DateFormatter().date(from: "2026-11-05T01:00:00Z")!
let fixtureCaptureID = String(repeating: "a", count: 64)

func validatedFixture(_ json: String, expectedCaptureID: String = fixtureCaptureID) throws -> ValidatedReceipt {
    let response = try JSONDecoder().decode(ReceiptRecognizeResponse.self, from: Data(json.utf8))
    return try ReceiptCaptureModel.validateReadyResponse(
        response,
        expectedCaptureID: expectedCaptureID,
        expectedBookID: "1",
        capturedAt: captureDate
    )
}

let visionReceipt = try ReceiptCaptureModel.validateReadyResponse(
    visionResponse,
    expectedCaptureID: fixtureCaptureID,
    expectedBookID: "1",
    capturedAt: captureDate
)
expect(visionReceipt.amountCents == 1230, "A vision response must preserve exact integer cents.")
expect(visionReceipt.note == "购买咖啡", "The semantic purchase description must survive native validation.")
expect(visionReceipt.transactionType == .income, "A confirmed income direction must survive native validation.")
let expectedVisionDate = ISO8601DateFormatter().date(from: "2026-11-04T02:20:00Z")!
expect(abs(visionReceipt.occurredAt.timeIntervalSince(expectedVisionDate)) < 1,
       "A valid explicit date from a supported source must be preserved.")

func expectCaptureDate(_ json: String, _ message: String) throws {
    let receipt = try validatedFixture(json)
    expect(abs(receipt.occurredAt.timeIntervalSince(captureDate)) < 0.001, message)
}

let missingDateJSON = visionJSON
    .replacingOccurrences(of: #""occurredAt":"2026-11-04T10:20:00","#, with: "")
    .replacingOccurrences(of: #""dateSource":"vision","#, with: "")
try expectCaptureDate(missingDateJSON, "A missing date and source must use the request capture time.")

let missingSourceJSON = visionJSON.replacingOccurrences(of: #""dateSource":"vision","#, with: "")
try expectCaptureDate(missingSourceJSON, "A valid date without its source must use the request capture time.")

let badDateJSON = visionJSON.replacingOccurrences(of: #""occurredAt":"2026-11-04T10:20:00""#, with: #""occurredAt":"not-a-date""#)
try expectCaptureDate(badDateJSON, "An invalid explicit date must use the request capture time.")

let captureSourceJSON = visionJSON.replacingOccurrences(of: #""dateSource":"vision""#, with: #""dateSource":"capture""#)
try expectCaptureDate(captureSourceJSON, "A capture source must use the request capture time even if occurredAt is populated.")

let unknownSourceJSON = visionJSON.replacingOccurrences(of: #""dateSource":"vision""#, with: #""dateSource":"unknown""#)
try expectCaptureDate(unknownSourceJSON, "An unknown date source must use the request capture time.")

let malformedOptionalJSON = visionJSON
    .replacingOccurrences(of: #""occurredAt":"2026-11-04T10:20:00""#, with: #""occurredAt":{"value":"invalid"}"#)
    .replacingOccurrences(of: #""dateSource":"vision""#, with: #""dateSource":73"#)
    .replacingOccurrences(of: #""merchant":"星巴克""#, with: #""merchant":["星巴克"]"#)
    .replacingOccurrences(of: #""note":"购买咖啡""#, with: #""note":{"text":"购买咖啡"}"#)
    .replacingOccurrences(of: #""categoryId":"5""#, with: #""categoryId":17"#)
let malformedOptionalReceipt = try validatedFixture(malformedOptionalJSON)
expect(malformedOptionalReceipt.merchant == nil && malformedOptionalReceipt.note == nil,
       "Malformed optional merchant and note values must be dropped without rejecting the receipt.")
expect(malformedOptionalReceipt.categoryID == nil,
       "A malformed optional category must be dropped so the local fallback can be used.")
expect(abs(malformedOptionalReceipt.occurredAt.timeIntervalSince(captureDate)) < 0.001,
       "Malformed optional date fields must use the request capture time.")

let longMerchantJSON = String(data: try JSONEncoder().encode(String(repeating: "店", count: 161)), encoding: .utf8)!
let longNoteJSON = String(data: try JSONEncoder().encode(String(repeating: "字", count: 501)), encoding: .utf8)!
let overlongOptionalJSON = visionJSON
    .replacingOccurrences(of: #""merchant":"星巴克""#, with: #""merchant":\#(longMerchantJSON)"#)
    .replacingOccurrences(of: #""note":"购买咖啡""#, with: #""note":\#(longNoteJSON)"#)
let overlongOptionalReceipt = try validatedFixture(overlongOptionalJSON)
expect(overlongOptionalReceipt.merchant == nil && overlongOptionalReceipt.note == nil,
       "Overlong optional text must be dropped without blocking saving.")

let noCategoryJSON = visionJSON.replacingOccurrences(of: #""categoryId":"5","#, with: "")
let noCategoryResponse = try JSONDecoder().decode(ReceiptRecognizeResponse.self, from: Data(noCategoryJSON.utf8))
let noCategoryReceipt = try ReceiptCaptureModel.validateReadyResponse(
    noCategoryResponse,
    expectedCaptureID: fixtureCaptureID,
    expectedBookID: "1",
    capturedAt: captureDate
)
expect(noCategoryReceipt.categoryID == nil && noCategoryReceipt.amountCents == 1230,
       "A confirmed expense without a category can be assigned to the local fallback.")

for (json, expectedID, message) in [
    (visionJSON.replacingOccurrences(of: #""amountCents":1230"#, with: #""amountCents":0"#), fixtureCaptureID, "A zero amount must remain rejected."),
    (visionJSON.replacingOccurrences(of: #""status":"ready""#, with: #""status":"needs_review""#), fixtureCaptureID, "A pending recognition must remain rejected."),
    (visionJSON, String(repeating: "b", count: 64), "A response with a mismatched capture identity must remain rejected."),
    (visionJSON.replacingOccurrences(of: #""bookId":"1""#, with: #""bookId":"2""#), fixtureCaptureID, "A response with a mismatched book identity must remain rejected."),
] {
    do {
        _ = try validatedFixture(json, expectedCaptureID: expectedID)
        fatalError(message)
    } catch {
        // Each malformed or non-ready fixture must fail validation.
    }
}


let legacyOCRJSON = #"{"requestId":"old-ocr-cache","captureId":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","status":"ready","amountCents":1230,"categoryId":"5","bookId":"1","merchant":"星巴克","note":"购买咖啡","occurredAt":"2026-11-04T10:20:00","dateSource":"ocr","model":"deepseek-flash"}"#
let legacyOCRResponse = try JSONDecoder().decode(ReceiptRecognizeResponse.self, from: Data(legacyOCRJSON.utf8))
expect(legacyOCRResponse.transactionType == .expense, "A cached response without a direction must remain an expense.")
do {
    _ = try ReceiptCaptureModel.validateReadyResponse(
        legacyOCRResponse,
        expectedCaptureID: fixtureCaptureID,
        expectedBookID: "1",
        capturedAt: captureDate
    )
    fatalError("A cached OCR response without an image mode must not be accepted as vision recognition.")
} catch let error as ReceiptCaptureModelError {
    expect(error.errorDescription?.contains("图片识别接口") == true, "A stale OCR response must produce actionable image-mode feedback.")
} catch {
    fatalError("A stale OCR response must fail with the image-mode validation error.")
}

let invalidDirectionJSON = visionJSON.replacingOccurrences(of: #""transactionType":"income""#, with: #""transactionType":"transfer""#)
expect((try? JSONDecoder().decode(ReceiptRecognizeResponse.self, from: Data(invalidDirectionJSON.utf8))) == nil,
       "An unsupported transaction direction must be rejected.")
let nullDirectionJSON = visionJSON.replacingOccurrences(of: #""transactionType":"income""#, with: #""transactionType":null"#)
expect((try? JSONDecoder().decode(ReceiptRecognizeResponse.self, from: Data(nullDirectionJSON.utf8))) == nil,
       "An explicit null transaction direction must be rejected rather than guessed.")

let paymentMentioningAnOlderRefund = ReceiptCaptureModel.deduplicationKey(
    pixelCaptureID: String(repeating: "3", count: 64),
    ocrText: firstScreenshotText + "\n备注：上次退款成功"
)
expect(paymentMentioningAnOlderRefund.identifier == first.identifier,
       "A purchase note mentioning an old refund must preserve ordinary payment deduplication.")

let refunded = ReceiptCaptureModel.deduplicationKey(
    pixelCaptureID: String(repeating: "e", count: 64),
    ocrText: "支付宝\n已退款\n交易单号：ALI202611040001\n退款单号：REF202611070001\n+6.90元"
)
for status in ["已退回", "已退还给对方", "已完成退款", "退款已到账"] {
    let alternative = ReceiptCaptureModel.deduplicationKey(
        pixelCaptureID: String(repeating: "4", count: 64),
        ocrText: "支付宝\n\(status)\n交易单号：ALI202611040001\n退款单号：REF202611070001\n+6.90元"
    )
    expect(alternative.identifier == refunded.identifier,
           "Completed refund status variants must use the same refund identity.")
}
let sameRefund = ReceiptCaptureModel.deduplicationKey(
    pixelCaptureID: String(repeating: "f", count: 64),
    ocrText: "支付宝\n退款成功\n交易单号：ALI202611040001\n退款单号：REF202611070001\n+6.90元"
)
let anotherRefund = ReceiptCaptureModel.deduplicationKey(
    pixelCaptureID: String(repeating: "1", count: 64),
    ocrText: "支付宝\n已退款\n交易单号：ALI202611040001\n退款单号：REF202611070002\n+6.90元"
)
expect(refunded.identifier != first.identifier, "A refund must not collide with its original expense.")
expect(refunded.identifier == sameRefund.identifier, "One refund ID remains stable across screenshots.")
expect(refunded.identifier != anotherRefund.identifier, "Distinct partial refunds remain distinct even on the same order.")
let refundWithoutReference = ReceiptCaptureModel.deduplicationKey(
    pixelCaptureID: String(repeating: "2", count: 64),
    ocrText: "支付宝\n已退款\n交易单号：ALI202611040001\n+6.90元"
)
expect(refundWithoutReference.identifier == String(repeating: "2", count: 64),
       "A refund without its own ID must use pixels rather than the original payment reference.")

let connectionError = URLError(.badURL, userInfo: [
    NSURLErrorFailingURLErrorKey: URL(string: "https://user:private-value@example.invalid/private-path?token=private-value")!,
    NSUnderlyingErrorKey: NSError(domain: "private-value", code: 42),
])
let metadata = ReceiptCaptureModel.connectionFailureMetadata(for: connectionError, at: captureDate)
let metadataJSON = String(data: try JSONEncoder().encode(metadata), encoding: .utf8)!
expect(metadata["errorCode"] == "-1000", "Connection diagnostics preserve the real error code.")
expect(metadata["failingOriginMatchesHub"] == "false", "Diagnostics distinguish an unexpected failing origin.")
expect(metadata["underlyingDomain"] == "other", "Unknown error domains are not logged verbatim.")
expect(!metadataJSON.contains("private-value") && !metadataJSON.contains("private-path") && !metadataJSON.contains("example.invalid"),
       "Diagnostics must omit URL credentials, query, path, and unrelated hostnames.")
let stringOnlyError = URLError(.badURL, userInfo: [NSURLErrorFailingURLStringErrorKey: "https://example.invalid/hidden?token=private-value"])
let stringMetadata = ReceiptCaptureModel.connectionFailureMetadata(for: stringOnlyError, at: captureDate)
expect(stringMetadata["failingURLStringPresent"] == "true" && stringMetadata["failingScheme"] == "https",
       "String-only failure URLs are classified without persisting their contents.")
expect(!String(describing: stringMetadata).contains("private-value"), "String URL contents must remain private.")
let imageURLError = URLError(.badURL, userInfo: [NSURLErrorFailingURLErrorKey: URL(string: "data:image/png;base64,cHJpdmF0ZS1pbWFnZQ==")!])
let imageMetadata = ReceiptCaptureModel.connectionFailureMetadata(for: imageURLError, at: captureDate)
expect(imageMetadata["failingScheme"] == "data" && !String(describing: imageMetadata).contains("cHJpdmF0ZS"),
       "Even a data URL error must not persist image bytes.")

var uploadRequest = URLRequest(url: ReceiptCaptureModel.endpoint)
uploadRequest.httpMethod = "POST"
uploadRequest.setValue("Bearer fixture", forHTTPHeaderField: "Authorization")
let unchangedBody = Data(#"{"captureId":"fixture-stable-id","imageDataUrl":"fixture-image"}"#.utf8)
let uploadResponse = HTTPURLResponse(url: ReceiptCaptureModel.endpoint, statusCode: 200, httpVersion: nil, headerFields: nil)!
var uploadAttempts: [Int] = []
let recoveredUpload = try await ReceiptCaptureModel.uploadWithBadURLRecovery(request: uploadRequest, body: unchangedBody) { request, body, attempt in
    uploadAttempts.append(attempt)
    expect(request.url == uploadRequest.url && request.httpMethod == "POST", "Retry must preserve URL and method.")
    expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture", "Retry must preserve the existing session header.")
    expect(body == unchangedBody, "Retry must reuse the exact encoded body and capture ID.")
    expect(request.httpBody == nil, "The body is supplied directly to the upload API.")
    if attempt == 1 { throw URLError(.badURL, userInfo: [NSURLErrorFailingURLErrorKey: ReceiptCaptureModel.endpoint]) }
    return (Data("ok".utf8), uploadResponse)
}
expect(uploadAttempts == [1, 2] && recoveredUpload.0 == Data("ok".utf8), "One matching intermittent badURL can recover once.")
var failedUploadAttempts = 0
do {
    _ = try await ReceiptCaptureModel.uploadWithBadURLRecovery(request: uploadRequest, body: unchangedBody) { _, _, _ in
        failedUploadAttempts += 1
        throw URLError(.badURL, userInfo: [NSURLErrorFailingURLErrorKey: ReceiptCaptureModel.endpoint])
    }
    fatalError("A repeated failure must be returned.")
} catch let error as URLError {
    expect(error.code == .badURL && failedUploadAttempts == 2, "Recovery must stop after the second failed attempt.")
}
for failure in [URLError(.timedOut), URLError(.badURL, userInfo: [NSURLErrorFailingURLErrorKey: URL(string: "https://example.invalid/")!])] {
    var count = 0
    do {
        _ = try await ReceiptCaptureModel.uploadWithBadURLRecovery(request: uploadRequest, body: unchangedBody) { _, _, _ in
            count += 1
            throw failure
        }
        fatalError("A non-retryable error must be returned.")
    } catch {
        expect(count == 1, "Timeouts and genuinely mismatched URLs must not be retried.")
    }
}
var businessFailureCalls = 0
let rejection = HTTPURLResponse(url: ReceiptCaptureModel.endpoint, statusCode: 429, httpVersion: nil, headerFields: nil)!
_ = try await ReceiptCaptureModel.uploadWithBadURLRecovery(request: uploadRequest, body: unchangedBody) { _, _, _ in
    businessFailureCalls += 1
    return (Data(), rejection)
}
expect(businessFailureCalls == 1, "An HTTP business rejection must not trigger network recovery.")

// Direct-mode routing: a stored key switches the capture to direct mode before any
// session or book requirement; without a key the server flow stays untouched.
let routingKeyStore = RecognitionKeyStore(storage: InMemoryRecognitionKeyStorage())
expect(ReceiptCaptureRouting.resolve(keyStore: routingKeyStore) == .server,
       "Without a stored key the capture must stay on the server flow.")
try routingKeyStore.store("routing-fixture-key")
expect(ReceiptCaptureRouting.resolve(keyStore: routingKeyStore) == .direct(apiKey: "routing-fixture-key"),
       "A stored key must route the capture to direct mode.")
try routingKeyStore.delete()
expect(ReceiptCaptureRouting.resolve(keyStore: routingKeyStore) == .server,
       "A deleted key must restore the server flow.")

print("Receipt capture model fixtures passed.")
