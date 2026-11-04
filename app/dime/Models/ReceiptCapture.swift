import CryptoKit
import Foundation
#if !RECEIPT_MODEL_ONLY
import CoreData
import ImageIO
import UniformTypeIdentifiers
import Vision
#endif

public struct ReceiptCaptureOutcome {
    public let message: String
}

struct ReceiptRecognizeResponse: Decodable {
    let requestId: String
    let captureId: String
    let status: String
    let reason: String?
    let amountCents: Int64?
    let categoryId: String?
    let bookId: String
    let merchant: String?
    let note: String?
    let occurredAt: String?
    let dateSource: String?
    let model: String?
}

struct ValidatedReceipt {
    let amountCents: Int64
    let categoryID: String
    let bookID: String
    let merchant: String?
    let note: String?
    let occurredAt: Date
}

struct ReceiptDeduplicationKey: Equatable {
    let identifier: String
    let usesBusinessReference: Bool
}

enum ReceiptCaptureModelError: Error, LocalizedError {
    case invalidDeduplicationKey
    case invalidResponse
    case responseMismatch
    case unsupportedStatus
    case invalidAmount
    case invalidCategory
    case invalidBook
    case invalidDate
    case invalidTextField

    var errorDescription: String? {
        switch self {
        case .invalidDeduplicationKey:
            return "截图校验失败。"
        case .invalidResponse, .responseMismatch, .unsupportedStatus:
            return "服务器返回的信息无效，本次未记账。"
        case .invalidAmount:
            return "无法确认唯一且有效的付款金额，本次未记账。"
        case .invalidCategory:
            return "无法确认当前账本中的支出分类，本次未记账。"
        case .invalidBook:
            return "服务器返回的账本与当前选择不一致，本次未记账。"
        case .invalidDate:
            return "无法确认有效的付款日期，本次未记账。"
        case .invalidTextField:
            return "服务器返回的商户或备注信息无效，本次未记账。"
        }
    }
}

enum ReceiptCaptureModel {
    private static let paymentReferencePattern = #"(?:商户订单编号|商户订单号|商户单号|商家单号|交易单号|支付订单号|支付单号|订单编号|订单号|交易流水号|支付流水号|流水号|merchant\s+order\s*(?:id|number|no\.?)|transaction\s*(?:id|number|no\.?)|payment\s*(?:id|number|no\.?)|order\s*(?:id|number|no\.?)|transaction\s+reference)\s*[:：#]?\s*([A-Za-z0-9][A-Za-z0-9_-]{11,})"#
    private static let paymentLabelOnlyPattern = #"(?:商户订单编号|商户订单号|商户单号|商家单号|交易单号|支付订单号|支付单号|订单编号|订单号|交易流水号|支付流水号|流水号|merchant\s+order\s*(?:id|number|no\.?)|transaction\s*(?:id|number|no\.?)|payment\s*(?:id|number|no\.?)|order\s*(?:id|number|no\.?)|transaction\s+reference)\s*[:：#]?\s*$"#
    private static let followingLineReferencePattern = #"^\s*[:：#]?\s*([A-Za-z0-9][A-Za-z0-9_-]{11,})\s*$"#

    static func captureID(normalizedPixels: Data) -> String {
        sha256Hex(normalizedPixels)
    }

    static func deduplicationKey(pixelCaptureID: String, ocrText: String) -> ReceiptDeduplicationKey {
        guard let source = paymentSource(in: ocrText),
              let reference = labeledPaymentReference(in: ocrText) else {
            return ReceiptDeduplicationKey(identifier: pixelCaptureID, usesBusinessReference: false)
        }

        var identityData = Data("com.example.personalbudget.receipt-business-dedup.v1\u{0}".utf8)
        identityData.append(Data(source.utf8))
        identityData.append(0)
        identityData.append(Data(reference.utf8))
        return ReceiptDeduplicationKey(
            identifier: sha256Hex(identityData),
            usesBusinessReference: true
        )
    }

    static func transactionID(deduplicationID: String) -> UUID? {
        guard deduplicationID.count == 64,
              deduplicationID.allSatisfy({ "0123456789abcdef".contains($0) }) else {
            return nil
        }

        var identityData = Data("com.example.personalbudget.receipt/".utf8)
        identityData.append(Data(deduplicationID.utf8))
        let digest = SHA256.hash(data: identityData)
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x50
        bytes[8] = (bytes[8] & 0x3f) | 0x80

        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        let uuidString = "\(hex.prefix(8))-\(hex.dropFirst(8).prefix(4))-\(hex.dropFirst(12).prefix(4))-\(hex.dropFirst(16).prefix(4))-\(hex.dropFirst(20))"
        return UUID(uuidString: uuidString)
    }

    static func validateReadyResponse(
        _ response: ReceiptRecognizeResponse,
        expectedCaptureID: String,
        expectedBookID: String,
        capturedAt: Date
    ) throws -> ValidatedReceipt {
        guard !response.requestId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              response.captureId == expectedCaptureID,
              response.bookId == expectedBookID else {
            throw response.bookId == expectedBookID ? ReceiptCaptureModelError.responseMismatch : ReceiptCaptureModelError.invalidBook
        }
        guard response.status == "ready", response.model == "deepseek-flash" else {
            throw ReceiptCaptureModelError.unsupportedStatus
        }
        guard let amountCents = response.amountCents,
              amountCents > 0,
              amountCents <= 1_000_000_000 else {
            throw ReceiptCaptureModelError.invalidAmount
        }
        guard let categoryID = clean(response.categoryId), !categoryID.isEmpty else {
            throw ReceiptCaptureModelError.invalidCategory
        }

        let occurredAt: Date
        if let rawDate = response.occurredAt {
            guard let parsed = parseISO8601(rawDate),
                  parsed.timeIntervalSince1970 > 0,
                  parsed <= capturedAt.addingTimeInterval(5 * 60) else {
                throw ReceiptCaptureModelError.invalidDate
            }
            occurredAt = parsed
        } else if response.dateSource == "capture" {
            occurredAt = capturedAt
        } else {
            throw ReceiptCaptureModelError.invalidDate
        }

        if let dateSource = response.dateSource,
           dateSource != "ocr" && dateSource != "capture" {
            throw ReceiptCaptureModelError.invalidDate
        }

        do {
            return ValidatedReceipt(
                amountCents: amountCents,
                categoryID: categoryID,
                bookID: expectedBookID,
                merchant: try clean(response.merchant, maximumLength: 160),
                note: try clean(response.note, maximumLength: 500),
                occurredAt: occurredAt
            )
        } catch {
            throw ReceiptCaptureModelError.invalidTextField
        }
    }

    private static func clean(_ value: String?) -> String? {
        guard let value else { return nil }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func labeledPaymentReference(in text: String) -> String? {
        let lines = text.components(separatedBy: .newlines)
        var references = Set<String>()
        let labelExpression = try? NSRegularExpression(pattern: paymentReferencePattern, options: [.caseInsensitive])
        let labelOnlyExpression = try? NSRegularExpression(pattern: paymentLabelOnlyPattern, options: [.caseInsensitive])
        let valueExpression = try? NSRegularExpression(pattern: followingLineReferencePattern)
        guard let labelExpression, let labelOnlyExpression, let valueExpression else { return nil }

        for index in lines.indices {
            let line = lines[index]
            let lineRange = NSRange(line.startIndex..<line.endIndex, in: line)
            if let match = labelExpression.firstMatch(in: line, range: lineRange),
               let range = Range(match.range(at: 1), in: line) {
                let candidate = String(line[range])
                if isValidPaymentReference(candidate) { references.insert(candidate) }
                continue
            }

            guard index + 1 < lines.count,
                  labelOnlyExpression.firstMatch(in: line, range: lineRange) != nil else { continue }
            let followingLine = lines[index + 1]
            let followingRange = NSRange(followingLine.startIndex..<followingLine.endIndex, in: followingLine)
            if let match = valueExpression.firstMatch(in: followingLine, range: followingRange),
               let range = Range(match.range(at: 1), in: followingLine) {
                let candidate = String(followingLine[range])
                if isValidPaymentReference(candidate) { references.insert(candidate) }
            }
        }

        guard references.count == 1 else { return nil }
        return references.first
    }

    private static func isValidPaymentReference(_ value: String) -> Bool {
        value.count >= 12
            && value.count <= 96
            && value.rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789")) != nil
    }

    private static func paymentSource(in text: String) -> String? {
        let normalized = text.lowercased()
        var sources = Set<String>()
        if normalized.contains("微信支付") || normalized.contains("财付通") || normalized.contains("wechat pay") || normalized.contains("wechatpay") {
            sources.insert("wechat")
        }
        if normalized.contains("支付宝") || normalized.contains("alipay") {
            sources.insert("alipay")
        }
        if normalized.contains("云闪付") || normalized.contains("银联") || normalized.contains("unionpay") {
            sources.insert("unionpay")
        }
        if normalized.range(of: #"\bapple\s*pay\b"#, options: .regularExpression) != nil {
            sources.insert("apple-pay")
        }
        guard sources.count == 1 else { return nil }
        return sources.first
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func clean(_ value: String?, maximumLength: Int) throws -> String? {
        guard let value else { return nil }
        let normalized = value
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalized.count <= maximumLength,
              !normalized.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw ReceiptCaptureModelError.invalidTextField
        }
        return normalized.isEmpty ? nil : normalized
    }

    private static func parseISO8601(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        if let date = standard.date(from: value) { return date }

        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.calendar = Calendar(identifier: .gregorian)
        local.timeZone = TimeZone(identifier: "Asia/Shanghai")
        local.isLenient = false
        for format in [
            "yyyy-MM-dd",
            "yyyy-MM-dd'T'HH:mm:ss.SSSSSS",
            "yyyy-MM-dd'T'HH:mm:ss.SSS",
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm",
        ] {
            local.dateFormat = format
            guard let date = local.date(from: value), local.string(from: date) == value else { continue }
            return date
        }
        return nil
    }
}

#if !RECEIPT_MODEL_ONLY
private struct ReceiptScreenshotAnalysis: Sendable {
    let captureID: String
    let ocrText: String
}

private enum ReceiptScreenshotAnalyzer {
    private static let maximumImageBytes = 20 * 1_024 * 1_024
    private static let maximumPixels = 12_000_000
    private static let maximumTextLength = 12_000

    static func analyze(_ imageData: Data) throws -> ReceiptScreenshotAnalysis {
        guard !imageData.isEmpty, imageData.count <= maximumImageBytes else {
            throw AnalyzerError.imageTooLarge
        }
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let rawWidth = properties[kCGImagePropertyPixelWidth] as? Int,
              let rawHeight = properties[kCGImagePropertyPixelHeight] as? Int,
              rawWidth > 0, rawHeight > 0,
              rawWidth <= 8_192, rawHeight <= 8_192,
              rawWidth.multipliedReportingOverflow(by: rawHeight).overflow == false,
              rawWidth * rawHeight <= maximumPixels else {
            throw AnalyzerError.invalidImage
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(rawWidth, rawHeight),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let orientedImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw AnalyzerError.invalidImage
        }

        let width = orientedImage.width
        let height = orientedImage.height
        guard width > 0, height > 0,
              width.multipliedReportingOverflow(by: height).overflow == false,
              width * height <= maximumPixels,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw AnalyzerError.invalidImage
        }

        let bytesPerRow = width * 4
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            throw AnalyzerError.invalidImage
        }
        context.interpolationQuality = .none
        context.draw(orientedImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        guard let normalizedImage = context.makeImage(), let pixels = context.data else {
            throw AnalyzerError.invalidImage
        }
        var normalizedBytes = Data("\(width)x\(height):rgba8-srgb:".utf8)
        normalizedBytes.append(Data(bytes: pixels, count: bytesPerRow * height))
        let captureID = ReceiptCaptureModel.captureID(normalizedPixels: normalizedBytes)

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: normalizedImage, options: [:])
        try handler.perform([request])

        let lines = (request.results ?? []).compactMap { observation -> OCRLine? in
            guard let text = observation.topCandidates(1).first?.string,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return OCRLine(
                text: text,
                x: observation.boundingBox.minX,
                y: observation.boundingBox.midY,
                height: observation.boundingBox.height
            )
        }
        var rows: [[OCRLine]] = []
        for line in lines.sorted(by: { $0.y > $1.y }) {
            if let row = rows.last {
                let averageY = row.map(\.y).reduce(0, +) / CGFloat(row.count)
                let rowHeight = row.map(\.height).max() ?? 0
                if abs(line.y - averageY) <= max(0.008, rowHeight * 0.65) {
                    rows[rows.count - 1].append(line)
                    continue
                }
            }
            rows.append([line])
        }
        let orderedText = rows.flatMap { $0.sorted(by: { $0.x < $1.x }) }
        let text = String(orderedText.map(\.text).joined(separator: "\n").prefix(maximumTextLength))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw AnalyzerError.noText }

        return ReceiptScreenshotAnalysis(captureID: captureID, ocrText: text)
    }

    private struct OCRLine {
        let text: String
        let x: CGFloat
        let y: CGFloat
        let height: CGFloat
    }

    private enum AnalyzerError: Error {
        case imageTooLarge
        case invalidImage
        case noText
    }
}

private struct ReceiptRecognizeRequest: Encodable {
    let ocrText: String
    let captureId: String
    let bookId: String
    let capturedAt: String
}

private enum ReceiptServiceError: Error {
    case invalidOrigin
    case invalidResponse
    case unauthorized
    case quotaExceeded
    case captureInProgress
    case httpStatus(Int)
}

private struct ReceiptServiceErrorPayload: Decodable {
    let code: String
}

private func isAllowedReceiptURL(_ url: URL) -> Bool {
    guard url.scheme?.lowercased() == "https",
          url.host?.lowercased() == "hub.example.com",
          url.user == nil,
          url.password == nil else { return false }
    return url.port == nil || url.port == 443
}

private final class ReceiptRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let source = response.url,
              let destination = request.url,
              isAllowedReceiptURL(source),
              isAllowedReceiptURL(destination) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

@MainActor
public final class ReceiptCapture {
    public static let shared = ReceiptCapture()

    private static let endpoint = URL(string: "https://hub.example.com/api/mobile/recognize")!

    private init() {}

    public func capture(imageData: Data, capturedAt: Date = Date()) async -> ReceiptCaptureOutcome {
        let token: String
        do {
            guard let current = try MobileSessionStore.shared.currentToken else {
                return ReceiptCaptureOutcome(message: "尚未连接工作台，本次未记账。")
            }
            token = current
        } catch {
            return ReceiptCaptureOutcome(message: "读取安全凭证失败，本次未记账：\(error.localizedDescription)")
        }

        guard let bookID = QianjiCategoryCatalog.shared.selectedBookID,
              !bookID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ReceiptCaptureOutcome(message: "请先选择并同步一个钱迹账本，本次未记账。")
        }

        let analysisTask = Task.detached(priority: .userInitiated) {
            try ReceiptScreenshotAnalyzer.analyze(imageData)
        }
        let analysis: ReceiptScreenshotAnalysis
        do {
            analysis = try await withTaskCancellationHandler {
                try await analysisTask.value
            } onCancel: {
                analysisTask.cancel()
            }
        } catch {
            return ReceiptCaptureOutcome(message: "截图无法识别，本次未上传或记账。")
        }
        guard !Task.isCancelled else {
            return ReceiptCaptureOutcome(message: "已取消，本次未记账。")
        }

        guard ReceiptPaymentEvidence.isSuccessfulPayment(analysis.ocrText) else {
            return ReceiptCaptureOutcome(message: "没有确认到付款成功，本次未上传识别文字，也未记账。")
        }
        guard !ReceiptPaymentEvidence.containsForeignCurrency(analysis.ocrText) else {
            return ReceiptCaptureOutcome(message: "截图显示了外币金额，本次未请求服务器识别，也未记账。")
        }
        let deduplicationKey = ReceiptCaptureModel.deduplicationKey(
            pixelCaptureID: analysis.captureID,
            ocrText: analysis.ocrText
        )
        guard let transactionID = ReceiptCaptureModel.transactionID(deduplicationID: deduplicationKey.identifier) else {
            return ReceiptCaptureOutcome(message: "截图校验失败，本次未记账。")
        }

        let controller = DataController.shared
        let context = controller.container.viewContext
        do {
            if try transactionExists(id: transactionID, in: context) {
                return ReceiptCaptureOutcome(message: "这张付款截图已记过，没有重复记账。")
            }
        } catch {
            return ReceiptCaptureOutcome(message: "检查本机账本失败，本次未记账。")
        }

        let response: ReceiptRecognizeResponse
        do {
            response = try await recognize(
                ocrText: analysis.ocrText,
                captureID: analysis.captureID,
                bookID: bookID,
                capturedAt: capturedAt,
                bearerToken: token
            )
        } catch ReceiptServiceError.unauthorized {
            do {
                try MobileSessionStore.shared.clear()
                return ReceiptCaptureOutcome(message: "工作台连接已过期，本次未记账，请重新连接。")
            } catch {
                return ReceiptCaptureOutcome(message: "工作台连接已过期，且本机凭证清理失败；本次未记账。")
            }
        } catch ReceiptServiceError.quotaExceeded {
            return ReceiptCaptureOutcome(message: "识别服务今天的额度已用完，本次未记账。")
        } catch ReceiptServiceError.captureInProgress {
            return ReceiptCaptureOutcome(message: "服务器仍在处理这张截图；本次尚未记入本机，可稍后再次尝试。")
        } catch {
            return ReceiptCaptureOutcome(message: "工作台识别失败或超时，本次未记账。")
        }

        guard response.captureId == analysis.captureID,
              response.bookId == bookID,
              !response.requestId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ReceiptCaptureOutcome(message: "服务器返回的信息与本次截图不匹配，本次未记账。")
        }
        guard response.status == "ready" else {
            if response.status == "needs_review" {
                let reason = response.reason.map(ReceiptPaymentEvidence.localizedReason).flatMap { $0.isEmpty ? nil : $0 }
                return ReceiptCaptureOutcome(message: reason.map { "需要人工确认：\($0)。未记账。" } ?? "付款信息无法安全确认，未记账。")
            }
            return ReceiptCaptureOutcome(message: "服务器无法确认这笔付款，本次未记账。")
        }
        guard response.model == "deepseek-flash" else {
            return ReceiptCaptureOutcome(message: "服务器没有提供有效的付款解析，本次未记账。")
        }

        let receipt: ValidatedReceipt
        do {
            receipt = try ReceiptCaptureModel.validateReadyResponse(
                response,
                expectedCaptureID: analysis.captureID,
                expectedBookID: bookID,
                capturedAt: capturedAt
            )
        } catch {
            return ReceiptCaptureOutcome(message: error.localizedDescription)
        }

        guard !Task.isCancelled else {
            return ReceiptCaptureOutcome(message: "已取消，本次未记账。")
        }
        guard QianjiCategoryCatalog.shared.selectedBookID == receipt.bookID else {
            return ReceiptCaptureOutcome(message: "钱迹账本已切换，请重新截图处理；本次未记账。")
        }

        do {
            switch try save(receipt, transactionID: transactionID, in: context, catalog: .shared) {
            case .saved(let categoryName):
                let amount = Self.money(receipt.amountCents)
                let merchant = receipt.merchant.map { " · \($0)" } ?? ""
                return ReceiptCaptureOutcome(message: "已记入本机账本：\(amount) · \(categoryName)\(merchant)。")
            case .duplicate:
                return ReceiptCaptureOutcome(message: "这张付款截图已记过，没有重复记账。")
            }
        } catch let error as ReceiptCaptureSaveError {
            return ReceiptCaptureOutcome(message: error.localizedDescription)
        } catch {
            return ReceiptCaptureOutcome(message: "保存到本机账本失败，本次未记账。")
        }
    }

    private func recognize(
        ocrText: String,
        captureID: String,
        bookID: String,
        capturedAt: Date,
        bearerToken: String
    ) async throws -> ReceiptRecognizeResponse {
        guard isAllowedReceiptURL(Self.endpoint) else { throw ReceiptServiceError.invalidOrigin }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let body = ReceiptRecognizeRequest(
            ocrText: ocrText,
            captureId: captureID,
            bookId: bookID,
            capturedAt: formatter.string(from: capturedAt)
        )

        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://hub.example.com", forHTTPHeaderField: "Origin")
        request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(body)

        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 20

        let redirectPolicy = ReceiptRedirectPolicy()
        let session = URLSession(configuration: configuration, delegate: redirectPolicy, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let (data, response) = try await session.data(for: request)
        guard data.count <= 256 * 1_024,
              let http = response as? HTTPURLResponse,
              http.url.map(isAllowedReceiptURL) == true else {
            throw ReceiptServiceError.invalidResponse
        }
        if http.statusCode == 401 { throw ReceiptServiceError.unauthorized }
        if http.statusCode == 429 { throw ReceiptServiceError.quotaExceeded }
        if http.statusCode == 409,
           let errorPayload = try? JSONDecoder().decode(ReceiptServiceErrorPayload.self, from: data),
           errorPayload.code == "MOBILE_CAPTURE_IN_PROGRESS" {
            throw ReceiptServiceError.captureInProgress
        }
        guard (200..<300).contains(http.statusCode) else {
            throw ReceiptServiceError.httpStatus(http.statusCode)
        }
        do {
            return try JSONDecoder().decode(ReceiptRecognizeResponse.self, from: data)
        } catch {
            throw ReceiptServiceError.invalidResponse
        }
    }

    private func transactionExists(id: UUID, in context: NSManagedObjectContext) throws -> Bool {
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.fetchLimit = 1
        request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
        return try context.performAndWait { try !context.fetch(request).isEmpty }
    }

    private enum SaveResult {
        case saved(categoryName: String)
        case duplicate
    }

    private enum ReceiptCaptureSaveError: Error, LocalizedError {
        case pendingLocalEdits
        case catalogUnavailable
        case categoryMismatch
        case dateUnavailable
        case contextNotMainQueue

        var errorDescription: String? {
            switch self {
            case .pendingLocalEdits:
                return "本机账本还有未保存的编辑；为避免混合保存，本次未记账。"
            case .catalogUnavailable:
                return "钱迹分类目录已变化或不完整，本次未记账。"
            case .categoryMismatch:
                return "返回的分类不是当前账本的支出分类，本次未记账。"
            case .dateUnavailable:
                return "付款日期无效，本次未记账。"
            case .contextNotMainQueue:
                return "本机账本上下文不可用，本次未记账。"
            }
        }
    }

    private func save(
        _ receipt: ValidatedReceipt,
        transactionID: UUID,
        in context: NSManagedObjectContext,
        catalog: QianjiCategoryCatalog
    ) throws -> SaveResult {
        guard context.concurrencyType == .mainQueueConcurrencyType else {
            throw ReceiptCaptureSaveError.contextNotMainQueue
        }
        let controller = DataController.shared
        do {
            if try transactionExists(id: transactionID, in: context) { return .duplicate }
        } catch {
            controller.saveError = nil
            throw error
        }

        guard !context.hasChanges else {
            controller.saveError = nil
            throw ReceiptCaptureSaveError.pendingLocalEdits
        }

        do {
            guard catalog.selectedBookID == receipt.bookID,
                  let record = catalog.record(bookID: receipt.bookID, categoryID: receipt.categoryID),
                  record.bookId == receipt.bookID,
                  record.type == 0 else {
                throw ReceiptCaptureSaveError.catalogUnavailable
            }
            let category = try catalog.managedCategory(for: record, context: context)
            guard category.income == false else { throw ReceiptCaptureSaveError.categoryMismatch }

            var calendar = Calendar(identifier: .gregorian)
            guard let timeZone = TimeZone(identifier: "Asia/Shanghai") else {
                throw ReceiptCaptureSaveError.dateUnavailable
            }
            calendar.timeZone = timeZone
            let date = receipt.occurredAt
            let day = calendar.startOfDay(for: date)
            guard let month = calendar.date(from: calendar.dateComponents([.year, .month], from: date)) else {
                throw ReceiptCaptureSaveError.dateUnavailable
            }

            let transaction = Transaction(context: context)
            transaction.id = transactionID
            transaction.category = category
            transaction.income = false
            transaction.amount = Double(receipt.amountCents) / 100
            transaction.note = Self.transactionNote(merchant: receipt.merchant, note: receipt.note)
            transaction.date = date
            transaction.day = day
            transaction.month = month
            transaction.onceRecurring = false
            transaction.recurringType = 0
            transaction.recurringCoefficient = 1

            try context.save()
            controller.saveError = nil
            return .saved(categoryName: category.wrappedName)
        } catch {
            context.rollback()
            controller.saveError = nil
            throw error
        }
    }

    private static func transactionNote(merchant: String?, note: String?) -> String {
        [merchant, note]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    private static func money(_ cents: Int64) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "CNY"
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.maximumFractionDigits = 2
        formatter.minimumFractionDigits = 2
        return formatter.string(from: NSDecimalNumber(value: cents).dividing(by: 100)) ?? "¥\(Double(cents) / 100)"
    }
}

private enum ReceiptPaymentEvidence {
    private static let successTerms = [
        "支付成功", "付款成功", "交易成功", "已支付", "付款完成",
        "payment successful", "payment completed", "paid successfully", "transaction successful",
    ]
    private static let disqualifyingTerms = [
        "转账", "退款", "退还", "付款失败", "支付失败", "交易失败", "交易关闭", "已取消", "已撤销",
        "transfer", "refund", "refunded", "payment failed", "transaction failed", "cancelled", "canceled", "voided",
    ]
    private static let foreignCurrencyTerms = [
        "usd", "us$", "eur", "€", "gbp", "£", "hkd", "hk$", "jpy", "krw", "₩", "cad", "aud", "sgd", "twd", "nt$", "chf",
    ]

    static func isSuccessfulPayment(_ text: String) -> Bool {
        let normalized = text.lowercased()
        guard !disqualifyingTerms.contains(where: normalized.contains) else { return false }
        return successTerms.contains(where: normalized.contains)
    }

    static func containsForeignCurrency(_ text: String) -> Bool {
        let normalized = text.lowercased()
        return foreignCurrencyTerms.contains(where: normalized.contains)
    }

    static func localizedReason(_ reason: String) -> String {
        let oneLine = reason
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        switch oneLine {
        case "PAYMENT_NOT_CONFIRMED": return "未确认付款成功"
        case "AMOUNT_AMBIGUOUS": return "金额不唯一"
        case "EXPENSE_NOT_CONFIRMED": return "无法确认这是支出"
        case "CATEGORY_NOT_CONFIRMED": return "无法确认支出分类"
        default: return String(oneLine.prefix(120))
        }
    }
}
#endif
