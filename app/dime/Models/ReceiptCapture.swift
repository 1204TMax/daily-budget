import CryptoKit
import Foundation
struct ReceiptRecognizeRequest: Encodable {
    let imageDataUrl: String
    let captureId: String
    let bookId: String
    let capturedAt: String
    let supportsIncome: Bool
}

#if !RECEIPT_MODEL_ONLY
import CoreData
import ImageIO
import UniformTypeIdentifiers
import Vision
#endif

public struct ReceiptCaptureOutcome {
    public let message: String
}

enum ReceiptTransactionType: String, Decodable, Equatable {
    case expense
    case income

    var isIncome: Bool { self == .income }
    var title: String { isIncome ? "收入" : "支出" }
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
    let inputMode: String?
    let transactionType: ReceiptTransactionType

    private enum CodingKeys: String, CodingKey {
        case requestId
        case captureId
        case status
        case reason
        case amountCents
        case categoryId
        case bookId
        case merchant
        case note
        case occurredAt
        case dateSource
        case model
        case inputMode
        case transactionType
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        requestId = try container.decode(String.self, forKey: .requestId)
        captureId = try container.decode(String.self, forKey: .captureId)
        status = try container.decode(String.self, forKey: .status)
        reason = try? container.decode(String.self, forKey: .reason)
        amountCents = try container.decodeIfPresent(Int64.self, forKey: .amountCents)
        categoryId = try? container.decode(String.self, forKey: .categoryId)
        bookId = try container.decode(String.self, forKey: .bookId)
        merchant = try? container.decode(String.self, forKey: .merchant)
        note = try? container.decode(String.self, forKey: .note)
        occurredAt = try? container.decode(String.self, forKey: .occurredAt)
        dateSource = try? container.decode(String.self, forKey: .dateSource)
        model = try container.decodeIfPresent(String.self, forKey: .model)
        inputMode = try container.decodeIfPresent(String.self, forKey: .inputMode)
        transactionType = container.contains(.transactionType)
            ? try container.decode(ReceiptTransactionType.self, forKey: .transactionType)
            : .expense
    }

    /// Lets direct recognition reuse the server response shape without a JSON round trip.
    init(
        requestId: String,
        captureId: String,
        status: String,
        reason: String? = nil,
        amountCents: Int64? = nil,
        categoryId: String? = nil,
        bookId: String,
        merchant: String? = nil,
        note: String? = nil,
        occurredAt: String? = nil,
        dateSource: String? = nil,
        model: String? = nil,
        inputMode: String? = nil,
        transactionType: ReceiptTransactionType = .expense
    ) {
        self.requestId = requestId
        self.captureId = captureId
        self.status = status
        self.reason = reason
        self.amountCents = amountCents
        self.categoryId = categoryId
        self.bookId = bookId
        self.merchant = merchant
        self.note = note
        self.occurredAt = occurredAt
        self.dateSource = dateSource
        self.model = model
        self.inputMode = inputMode
        self.transactionType = transactionType
    }
}

struct ValidatedReceipt {
    let amountCents: Int64
    let categoryID: String?
    let bookID: String
    let transactionType: ReceiptTransactionType
    let merchant: String?
    let note: String?
    let occurredAt: Date
}

struct ReceiptDeduplicationKey: Equatable {
    let identifier: String
    let usesBusinessReference: Bool
}

/// Which backend one capture uses, resolved before the screenshot is analyzed so a stored
/// key always means the image never leaves the device.
enum ReceiptCaptureRouting {
    enum Resolution: Equatable {
        case direct(apiKey: String)
        case server
        case keyUnavailable
    }

    /// A stored key switches to direct mode; a Keychain failure must not silently fall back
    /// to the hub, because that would send the screenshot off-device unintentionally.
    @MainActor
    static func resolve() -> Resolution {
        resolve(keyStore: .shared)
    }

    @MainActor
    static func resolve(keyStore: RecognitionKeyStore) -> Resolution {
        do {
            if let key = try keyStore.key() { return .direct(apiKey: key) }
            return .server
        } catch {
            return .keyUnavailable
        }
    }
}

enum ReceiptCaptureModelError: Error, LocalizedError {
    case invalidDeduplicationKey
    case invalidResponse
    case responseMismatch
    case unsupportedStatus
    case unsupportedModel
    case unsupportedInputMode
    case invalidAmount
    case invalidBook

    var errorDescription: String? {
        switch self {
        case .invalidDeduplicationKey:
            return "截图校验失败。"
        case .invalidResponse, .responseMismatch, .unsupportedStatus:
            return "服务器返回的信息无效，本次未记账。"
        case .unsupportedModel:
            return "工作台没有使用 DeepSeek Flash 识别截图，本次未记账；请检查工作台的识别服务配置。"
        case .unsupportedInputMode:
            return "工作台没有确认使用截图进行图片识别，本次未记账；请检查工作台的图片识别接口。"
        case .invalidAmount:
            return "无法确认唯一且有效的交易金额，本次未记账。"
        case .invalidBook:
            return "服务器返回的账本与当前选择不一致，本次未记账。"
        }
    }
}

enum ReceiptCaptureModel {
    private static let paymentReferencePattern = #"(?:商户订单编号|商户订单号|商户单号|商家单号|交易单号|支付订单号|支付单号|订单编号|订单号|交易流水号|支付流水号|流水号|merchant\s+order\s*(?:id|number|no\.?)|transaction\s*(?:id|number|no\.?)|payment\s*(?:id|number|no\.?)|order\s*(?:id|number|no\.?)|transaction\s+reference)\s*[:：#]?\s*([A-Za-z0-9][A-Za-z0-9_-]{11,})"#
    private static let paymentLabelOnlyPattern = #"(?:商户订单编号|商户订单号|商户单号|商家单号|交易单号|支付订单号|支付单号|订单编号|订单号|交易流水号|支付流水号|流水号|merchant\s+order\s*(?:id|number|no\.?)|transaction\s*(?:id|number|no\.?)|payment\s*(?:id|number|no\.?)|order\s*(?:id|number|no\.?)|transaction\s+reference)\s*[:：#]?\s*$"#
    private static let followingLineReferencePattern = #"^\s*[:：#]?\s*([A-Za-z0-9][A-Za-z0-9_-]{11,})\s*$"#

    static let endpoint = URL(string: HubConfiguration.origin.absoluteString + "/api/mobile/recognize")!

    @MainActor
    static func uploadWithBadURLRecovery(
        request: URLRequest,
        body: Data,
        upload: (URLRequest, Data, Int) async throws -> (Data, URLResponse)
    ) async throws -> (Data, URLResponse) {
        do {
            return try await upload(request, body, 1)
        } catch let error as URLError {
            let rawURL = (error as NSError).userInfo[NSURLErrorFailingURLStringErrorKey] as? String
            let failingURL = error.failingURL ?? rawURL.flatMap { URL(string: $0) }
            guard error.code == .badURL, request.url == endpoint, failingURL == endpoint else { throw error }
            guard !Task.isCancelled else { throw URLError(.cancelled) }
            return try await upload(request, body, 2)
        }
    }

    static func connectionFailureMetadata(for error: URLError, at date: Date) -> [String: String] {
        let knownDomains = [NSURLErrorDomain, NSPOSIXErrorDomain, NSOSStatusErrorDomain, "kCFErrorDomainCFNetwork"]
        let rawURLString = (error as NSError).userInfo[NSURLErrorFailingURLStringErrorKey] as? String
        let url = error.failingURL ?? rawURLString.flatMap { URL(string: $0) }
        let matchesHub = url?.scheme == "https" && url?.host?.lowercased() == HubConfiguration.host
        let scheme = url?.scheme ?? "missing"
        var metadata = [
            "timestamp": ISO8601DateFormatter().string(from: date),
            "stage": "url_session",
            "errorDomain": NSURLErrorDomain,
            "errorCode": String(error.code.rawValue),
            "endpoint": endpoint.absoluteString,
            "failingURLPresent": String(url != nil),
            "failingURLStringPresent": String(rawURLString != nil),
            "failingScheme": ["https", "http", "data", "file", "missing"].contains(scheme) ? scheme : "other",
            "failingOriginMatchesHub": String(matchesHub),
            "failingPathMatchesEndpoint": String(matchesHub && url?.path == "/api/mobile/recognize"),
            "failingURLHasQuery": String(url?.query != nil),
            "failingURLHasCredentials": String(url?.user != nil || url?.password != nil),
        ]
        if let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError {
            metadata["underlyingDomain"] = knownDomains.contains(underlying.domain) ? underlying.domain : "other"
            metadata["underlyingCode"] = String(underlying.code)
        }
        return metadata
    }

    static func captureID(normalizedPixels: Data) -> String {
        sha256Hex(normalizedPixels)
    }

    static func imageRequestID(pixelCaptureID: String) -> String {
        var identityData = Data("com.example.personalbudget.receipt-image-request.v2\u{0}".utf8)
        identityData.append(Data(pixelCaptureID.utf8))
        return sha256Hex(identityData)
    }

    static func deduplicationKey(pixelCaptureID: String, ocrText: String) -> ReceiptDeduplicationKey {
        if ocrText.range(of: #"(?:^|\n)\s*(?:退款状态\s*[:：]?\s*)?(?:已退款|退款成功|退款已完成|退款完成|已完成退款|退款已到账|退款到账成功|已退回|已退给|已退还给)"#, options: .regularExpression) != nil {
            guard let source = paymentSource(in: ocrText),
                  let reference = labeledReference(
                    in: ocrText,
                    pattern: #"(?:退款(?:订单)?(?:编号|单号|流水号|号)|refund\s*(?:id|number|no\.?))\s*[:：#]?\s*([A-Za-z0-9][A-Za-z0-9_-]{11,})"#,
                    labelOnlyPattern: #"(?:退款(?:订单)?(?:编号|单号|流水号|号)|refund\s*(?:id|number|no\.?))\s*[:：#]?\s*$"#
                  ) else {
                return ReceiptDeduplicationKey(identifier: pixelCaptureID, usesBusinessReference: false)
            }
            var identityData = Data("com.example.personalbudget.receipt-refund-dedup.v1\u{0}".utf8)
            identityData.append(Data(source.utf8))
            identityData.append(0)
            identityData.append(Data(reference.utf8))
            return ReceiptDeduplicationKey(identifier: sha256Hex(identityData), usesBusinessReference: true)
        }
        guard let source = paymentSource(in: ocrText),
              let reference = labeledReference(in: ocrText, pattern: paymentReferencePattern, labelOnlyPattern: paymentLabelOnlyPattern) else {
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
        guard response.status == "ready" else {
            throw ReceiptCaptureModelError.unsupportedStatus
        }
        guard response.model == "deepseek-flash" else { throw ReceiptCaptureModelError.unsupportedModel }
        guard response.inputMode == "image" else { throw ReceiptCaptureModelError.unsupportedInputMode }
        guard let amountCents = response.amountCents,
              amountCents > 0,
              amountCents <= 1_000_000_000 else {
            throw ReceiptCaptureModelError.invalidAmount
        }
        let occurredAt: Date
        if response.dateSource == "ocr" || response.dateSource == "vision",
           let rawDate = response.occurredAt,
           let parsed = parseISO8601(rawDate),
           parsed.timeIntervalSince1970 > 0,
           parsed <= capturedAt.addingTimeInterval(5 * 60) {
            occurredAt = parsed
        } else {
            occurredAt = capturedAt
        }

        return ValidatedReceipt(
            amountCents: amountCents,
            categoryID: clean(response.categoryId),
            bookID: expectedBookID,
            transactionType: response.transactionType,
            merchant: cleanOptionalText(response.merchant, maximumLength: 160),
            note: cleanOptionalText(response.note, maximumLength: 500),
            occurredAt: occurredAt
        )
    }

    private static func clean(_ value: String?) -> String? {
        guard let value else { return nil }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func labeledReference(in text: String, pattern: String, labelOnlyPattern: String) -> String? {
        let lines = text.components(separatedBy: .newlines)
        var references = Set<String>()
        let labelExpression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        let labelOnlyExpression = try? NSRegularExpression(pattern: labelOnlyPattern, options: [.caseInsensitive])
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

    private static func cleanOptionalText(_ value: String?, maximumLength: Int) -> String? {
        guard let value else { return nil }
        let normalized = value
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalized.count <= maximumLength,
              !normalized.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            return nil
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
    let pixelCaptureID: String
    let requestCaptureID: String
    let ocrText: String
    let imageDataURL: String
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
        let pixelCaptureID = ReceiptCaptureModel.captureID(normalizedPixels: normalizedBytes)
        let requestCaptureID = ReceiptCaptureModel.imageRequestID(pixelCaptureID: pixelCaptureID)

        let uploadOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2_048,
        ]
        guard let uploadImage = CGImageSourceCreateThumbnailAtIndex(source, 0, uploadOptions as CFDictionary) else {
            throw AnalyzerError.invalidImage
        }
        let jpeg = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw AnalyzerError.invalidImage
        }
        CGImageDestinationAddImage(destination, uploadImage, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination), jpeg.length <= 2 * 1_024 * 1_024 else {
            throw AnalyzerError.imageTooLarge
        }
        let imageDataURL = "data:image/jpeg;base64," + (jpeg as Data).base64EncodedString()

        // OCR is optional and only supports local transaction-reference deduplication.
        // The provider reads the screenshot itself, including when OCR returns no text.
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: normalizedImage, options: [:])
        try? handler.perform([request])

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
        return ReceiptScreenshotAnalysis(
            pixelCaptureID: pixelCaptureID,
            requestCaptureID: requestCaptureID,
            ocrText: text,
            imageDataURL: imageDataURL
        )
    }

    static func failureMessage(for error: Error) -> String {
        switch error as? AnalyzerError {
        case .imageTooLarge:
            return "截图过大，无法处理；请裁剪截图后重试。"
        case .invalidImage:
            return "无法读取截图；请把快捷指令“截屏”动作的图片直接传给识别动作。"
        case nil:
            return "截图无法处理；请确认快捷指令传入了图片后重试。"
        }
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
    }
}

private enum ReceiptServiceError: Error {
    case invalidOrigin
    case invalidResponse
    case unauthorized
    case scopeDenied
    case quotaExceeded
    case captureInProgress
    case captureConflict
    case invalidImage
    case imageTooLarge
    case invalidRequest
    case catalogUnavailable
    case providerUnavailable
    case providerFailed
    case providerTimeout
    case resultNotSaved
    case networkUnavailable
    case timeout
    case httpStatus(Int)
}

private struct ReceiptServiceErrorPayload: Decodable {
    let code: String
}

private func isAllowedReceiptURL(_ url: URL) -> Bool {
    guard url.scheme?.lowercased() == "https",
          url.host?.lowercased() == HubConfiguration.host,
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

    private static let endpoint = ReceiptCaptureModel.endpoint

    private init() {}

    public func capture(imageData: Data, capturedAt: Date = Date()) async -> ReceiptCaptureOutcome {
        // Resolve the mode first: with a stored DeepSeek key the screenshot must not leave
        // the device, so neither the hub session nor the synced 钱迹 ledger is required.
        let directAPIKey: String?
        switch ReceiptCaptureRouting.resolve() {
        case .direct(let key):
            directAPIKey = key
        case .server:
            directAPIKey = nil
        case .keyUnavailable:
            return ReceiptCaptureOutcome(message: "读取本机识别密钥失败，本次未记账。")
        }

        let token: String?
        if directAPIKey == nil {
            do {
            guard let current = try MobileSessionStore.shared.currentToken else {
                // Standalone installs have no hub: point them at the direct-mode key page.
                return ReceiptCaptureOutcome(message: "尚未连接工作台，也没有本机识别密钥；可在设置的「截图识别」里保存 DeepSeek 密钥，本次未记账。")
            }
                token = current
            } catch {
                return ReceiptCaptureOutcome(message: "读取安全凭证失败，本次未记账：\(error.localizedDescription)")
            }
        } else {
            token = nil
        }

        let bookID: String
        if directAPIKey == nil {
            guard let selected = QianjiCategoryCatalog.shared.selectedBookID,
                  !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return ReceiptCaptureOutcome(message: "请先选择并同步一个钱迹账本，本次未记账。")
            }
            bookID = selected
        } else {
            bookID = ReceiptDirectRecognition.localBookID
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
            return ReceiptCaptureOutcome(message: ReceiptScreenshotAnalyzer.failureMessage(for: error))
        }
        guard !Task.isCancelled else {
            return ReceiptCaptureOutcome(message: "已取消，本次未记账。")
        }

        let deduplicationKey = ReceiptCaptureModel.deduplicationKey(
            pixelCaptureID: analysis.pixelCaptureID,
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
            if let directAPIKey {
                // Direct mode books against the device's own flat category ledger; without
                // usable local categories there is nothing to map the answer onto.
                let localCategories = Self.localRecognitionCategories(in: context)
                guard !localCategories.expense.isEmpty || !localCategories.income.isEmpty else {
                    return ReceiptCaptureOutcome(message: "本机还没有可用的收支分类，请先添加分类后重试，本次未记账。")
                }
                response = try await ReceiptDirectRecognition.recognize(
                    apiKey: directAPIKey,
                    imageDataURL: analysis.imageDataURL,
                    captureID: analysis.requestCaptureID,
                    capturedAt: capturedAt,
                    expenseCategories: localCategories.expense,
                    incomeCategories: localCategories.income
                )
            } else {
                guard let bearerToken = token else {
                    return ReceiptCaptureOutcome(message: "尚未连接工作台，本次未记账。")
                }
                response = try await recognize(
                    imageDataURL: analysis.imageDataURL,
                    captureID: analysis.requestCaptureID,
                    bookID: bookID,
                    capturedAt: capturedAt,
                    bearerToken: bearerToken
                )
            }
        } catch ReceiptServiceError.unauthorized {
            do {
                try MobileSessionStore.shared.clear()
                return ReceiptCaptureOutcome(message: "工作台连接已过期，本次未记账，请重新连接。")
            } catch {
                return ReceiptCaptureOutcome(message: "工作台连接已过期，且本机凭证清理失败；本次未记账。")
            }
        } catch ReceiptServiceError.scopeDenied {
            return ReceiptCaptureOutcome(message: "工作台连接没有截图识别权限；请重新连接工作台后再试，本次未记账。")
        } catch ReceiptServiceError.quotaExceeded {
            return ReceiptCaptureOutcome(message: "识别服务今天的额度已用完，本次未记账。")
        } catch ReceiptServiceError.captureInProgress {
            return ReceiptCaptureOutcome(message: "服务器仍在处理这张截图；本次尚未记入本机，可稍后再次尝试。")
        } catch ReceiptServiceError.captureConflict {
            return ReceiptCaptureOutcome(message: "服务器已有冲突的截图记录；请重新截取付款页面后再试，本次未记账。")
        } catch ReceiptServiceError.invalidImage {
            return ReceiptCaptureOutcome(message: "工作台无法读取这张截图；请从快捷指令“截屏”动作直接传图，本次未记账。")
        } catch ReceiptServiceError.imageTooLarge {
            return ReceiptCaptureOutcome(message: "截图超出服务处理大小；请裁剪后重试，本次未记账。")
        } catch ReceiptServiceError.invalidRequest {
            return ReceiptCaptureOutcome(message: "截图识别请求与工作台接口不匹配；请更新 App 后重试，本次未记账。")
        } catch ReceiptServiceError.catalogUnavailable {
            return ReceiptCaptureOutcome(message: "工作台暂时读不到所选钱迹账本的分类；请同步账本后重试，本次未记账。")
        } catch ReceiptServiceError.providerUnavailable {
            return ReceiptCaptureOutcome(message: "工作台的 DeepSeek Flash 识图服务未就绪；请稍后重试，本次未记账。")
        } catch ReceiptServiceError.providerTimeout {
            return ReceiptCaptureOutcome(message: "DeepSeek Flash 识图超时；请稍后重试，本次未记账。")
        } catch ReceiptServiceError.providerFailed {
            return ReceiptCaptureOutcome(message: "DeepSeek Flash 识图暂时失败；请稍后重试，本次未记账。")
        } catch ReceiptServiceError.resultNotSaved {
            return ReceiptCaptureOutcome(message: "工作台没有保存本次识别结果；请稍后重试，本次未记账。")
        } catch ReceiptServiceError.networkUnavailable {
            return ReceiptCaptureOutcome(message: "无法连接工作台；请检查 iPhone 网络后重试，本次未记账。")
        } catch ReceiptServiceError.timeout {
            return ReceiptCaptureOutcome(message: "连接工作台超时；请确认网络后重试，本次未记账。")
        } catch ReceiptServiceError.httpStatus(let status) {
            return ReceiptCaptureOutcome(message: "工作台暂时无法识别（HTTP \(status)）；请稍后重试，本次未记账。")
        } catch ReceiptServiceError.invalidResponse {
            return ReceiptCaptureOutcome(message: "工作台返回的识别结果无法读取，本次未记账。")
        } catch let error as URLError {
            if error.code == .badURL {
                return ReceiptCaptureOutcome(message: "工作台请求地址解析失败（-1000），本次未记账。")
            }
            if error.code == .cancelled || Task.isCancelled {
                return ReceiptCaptureOutcome(message: "截图识别已取消，本次未记账。")
            }
            return ReceiptCaptureOutcome(message: "连接工作台失败（\(error.code.rawValue)），本次未记账。")
        } catch let error as ReceiptDirectError {
            // Direct-mode failures never mention the API key.
            return ReceiptCaptureOutcome(message: error.localizedDescription)
        } catch {
            return ReceiptCaptureOutcome(message: "截图识别未能完成，本次未记账。")
        }

        guard response.captureId == analysis.requestCaptureID,
              response.bookId == bookID,
              !response.requestId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ReceiptCaptureOutcome(message: "服务器返回的信息与本次截图不匹配，本次未记账。")
        }
        guard response.inputMode == "image" else {
            return ReceiptCaptureOutcome(message: ReceiptCaptureModelError.unsupportedInputMode.localizedDescription)
        }
        guard response.status == "ready" else {
            if response.status == "needs_review" {
                let reason = response.reason.map(ReceiptReviewReason.localizedReason).flatMap { $0.isEmpty ? nil : $0 }
                return ReceiptCaptureOutcome(message: reason.map { "需要人工确认：\($0)。未记账。" } ?? "付款信息无法安全确认，未记账。")
            }
            return ReceiptCaptureOutcome(message: "服务器无法确认这笔付款，本次未记账。")
        }

        let receipt: ValidatedReceipt
        do {
            receipt = try ReceiptCaptureModel.validateReadyResponse(
                response,
                expectedCaptureID: analysis.requestCaptureID,
                expectedBookID: bookID,
                capturedAt: capturedAt
            )
        } catch {
            return ReceiptCaptureOutcome(message: error.localizedDescription)
        }

        guard !Task.isCancelled else {
            return ReceiptCaptureOutcome(message: "已取消，本次未记账。")
        }
        // Direct mode has no hub-synced book; server mode re-checks the book that was offered.
        guard directAPIKey != nil || QianjiCategoryCatalog.shared.selectedBookID == receipt.bookID else {
            return ReceiptCaptureOutcome(message: "钱迹账本已切换，请重新截图处理；本次未记账。")
        }

        do {
            switch try save(receipt, transactionID: transactionID, in: context, catalog: .shared) {
            case .saved(let categoryName):
                let amount = Self.money(receipt.amountCents)
                let details = [receipt.note ?? receipt.merchant, categoryName, amount].compactMap { $0 }
                return ReceiptCaptureOutcome(message: "已记\(receipt.transactionType.title)：\(details.joined(separator: " · "))。")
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
        imageDataURL: String,
        captureID: String,
        bookID: String,
        capturedAt: Date,
        bearerToken: String
    ) async throws -> ReceiptRecognizeResponse {
        guard isAllowedReceiptURL(Self.endpoint) else { throw ReceiptServiceError.invalidOrigin }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let body = ReceiptRecognizeRequest(
            imageDataUrl: imageDataURL,
            captureId: captureID,
            bookId: bookID,
            capturedAt: formatter.string(from: capturedAt),
            supportsIncome: true
        )

        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(HubConfiguration.origin.absoluteString, forHTTPHeaderField: "Origin")
        request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        let uploadBody = try JSONEncoder().encode(body)

        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 30

        let data: Data
        let response: URLResponse
        var attempts = 0
        var lastConnectionError: URLError?
        do {
            (data, response) = try await ReceiptCaptureModel.uploadWithBadURLRecovery(request: request, body: uploadBody) { request, body, attempt in
                attempts = attempt
                let redirectPolicy = ReceiptRedirectPolicy()
                let session = URLSession(configuration: configuration, delegate: redirectPolicy, delegateQueue: nil)
                defer { session.finishTasksAndInvalidate() }
                do {
                    return try await session.upload(for: request, from: body)
                } catch let error as URLError {
                    lastConnectionError = error
                    if error.code != .cancelled { self.recordConnectionFailure(error, attempt: attempt) }
                    throw error
                }
            }
            if attempts == 2, let error = lastConnectionError {
                recordConnectionFailure(error, attempt: attempts, recovered: true, httpStatus: (response as? HTTPURLResponse)?.statusCode)
            }
        } catch let error as URLError {
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                throw ReceiptServiceError.networkUnavailable
            case .timedOut:
                throw ReceiptServiceError.timeout
            default:
                throw error
            }
        }
        guard data.count <= 256 * 1_024,
              let http = response as? HTTPURLResponse,
              http.url.map(isAllowedReceiptURL) == true else {
            throw ReceiptServiceError.invalidResponse
        }
        if http.statusCode == 401 { throw ReceiptServiceError.unauthorized }
        if http.statusCode == 429 { throw ReceiptServiceError.quotaExceeded }
        if let errorPayload = try? JSONDecoder().decode(ReceiptServiceErrorPayload.self, from: data) {
            switch errorPayload.code {
            case "MOBILE_SCOPE_DENIED": throw ReceiptServiceError.scopeDenied
            case "MOBILE_CAPTURE_IN_PROGRESS": throw ReceiptServiceError.captureInProgress
            case "MOBILE_CAPTURE_ID_CONFLICT": throw ReceiptServiceError.captureConflict
            case "MOBILE_CAPTURE_IMAGE_INVALID": throw ReceiptServiceError.invalidImage
            case "MOBILE_CAPTURE_IMAGE_TOO_LARGE", "MOBILE_CAPTURE_BODY_TOO_LARGE": throw ReceiptServiceError.imageTooLarge
            case "MOBILE_CAPTURE_JSON_INVALID", "MOBILE_CAPTURE_BODY_INVALID", "MOBILE_CAPTURE_CONTENT_TYPE_INVALID",
                 "MOBILE_CAPTURE_ID_INVALID", "MOBILE_CAPTURE_BOOK_ID_INVALID", "MOBILE_CAPTURE_TIME_INVALID":
                throw ReceiptServiceError.invalidRequest
            case "MOBILE_CAPTURE_CATALOG_UNAVAILABLE": throw ReceiptServiceError.catalogUnavailable
            case "MOBILE_CAPTURE_PROVIDER_UNAVAILABLE": throw ReceiptServiceError.providerUnavailable
            case "MOBILE_CAPTURE_PROVIDER_TIMEOUT": throw ReceiptServiceError.providerTimeout
            case "MOBILE_CAPTURE_PROVIDER_FAILED": throw ReceiptServiceError.providerFailed
            case "MOBILE_CAPTURE_RESULT_NOT_SAVED": throw ReceiptServiceError.resultNotSaved
            default: break
            }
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

    private func recordConnectionFailure(_ error: URLError, attempt: Int = 1, recovered: Bool = false, httpStatus: Int? = nil) {
        var metadata = ReceiptCaptureModel.connectionFailureMetadata(for: error, at: Date())
        metadata["appVersion"] = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        metadata["appBuild"] = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        metadata["attemptCount"] = String(attempt)
        metadata["connectionRecoveredAfterRetry"] = String(recovered)
        metadata["httpStatus"] = httpStatus.map(String.init)
        do {
            let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let data = try JSONEncoder().encode(metadata)
            var fileURL = directory.appendingPathComponent("ReceiptConnectionFailure.json")
            try data.write(to: fileURL, options: .atomic)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try fileURL.setResourceValues(values)
        } catch {
            NSLog("receipt_connection_diagnostic_write_failed")
        }
    }

    private func transactionExists(id: UUID, in context: NSManagedObjectContext) throws -> Bool {
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.fetchLimit = 1
        request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
        return try context.performAndWait { try !context.fetch(request).isEmpty }
    }

    /// The device's own flat category ledger, offered to the model in direct mode the same
    /// way the hub offers its synced 钱迹 catalog (same name-length cap, IDs deduplicated).
    private static func localRecognitionCategories(
        in context: NSManagedObjectContext
    ) -> (expense: [ReceiptDirectCategory], income: [ReceiptDirectCategory]) {
        let request = NSFetchRequest<Category>(entityName: "Category")
        request.sortDescriptors = [NSSortDescriptor(key: "dateCreated", ascending: true)]
        let records = (try? context.performAndWait { try context.fetch(request) }) ?? []
        var seenIDs = Set<UUID>()
        var expense: [ReceiptDirectCategory] = []
        var income: [ReceiptDirectCategory] = []
        for record in records {
            guard let id = record.id, seenIDs.insert(id).inserted else { continue }
            let name = record.wrappedName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 4_096 else { continue }
            let isIncome = record.income
            let entry = ReceiptDirectCategory(
                id: id.uuidString,
                bookId: ReceiptDirectRecognition.localBookID,
                name: name,
                parentId: nil,
                type: isIncome ? 1 : 0
            )
            if isIncome {
                income.append(entry)
            } else {
                expense.append(entry)
            }
        }
        return (expense, income)
    }

    private static func localCategory(
        for id: UUID,
        in context: NSManagedObjectContext
    ) throws -> Category? {
        let request = NSFetchRequest<Category>(entityName: "Category")
        request.fetchLimit = 1
        request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
        return try context.performAndWait { try context.fetch(request).first }
    }

    private enum SaveResult {
        case saved(categoryName: String)
        case duplicate
    }

    private enum ReceiptCaptureSaveError: Error, LocalizedError {
        case pendingLocalEdits
        case catalogUnavailable
        case categoryMismatch
        case directCategoryUnavailable
        case dateUnavailable
        case contextNotMainQueue

        var errorDescription: String? {
            switch self {
            case .pendingLocalEdits:
                return "本机账本还有未保存的编辑；为避免混合保存，本次未记账。"
            case .catalogUnavailable:
                return "钱迹分类目录已变化或不完整，本次未记账。"
            case .categoryMismatch:
                return "本机分类与本次收支方向不一致，本次未记账。"
            case .directCategoryUnavailable:
                return "本机分类已变化，与识别结果不匹配，本次未记账。"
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
            guard receipt.bookID == ReceiptDirectRecognition.localBookID || catalog.selectedBookID == receipt.bookID else {
                throw ReceiptCaptureSaveError.catalogUnavailable
            }
            let isIncome = receipt.transactionType.isIncome
            let category: Category
            if receipt.bookID == ReceiptDirectRecognition.localBookID {
                // Direct mode: the model chose from the device's own category ledger,
                // addressed by its local UUID instead of a 钱迹 mapping.
                guard let rawID = receipt.categoryID,
                      let localID = UUID(uuidString: rawID),
                      let resolved = try Self.localCategory(for: localID, in: context) else {
                    throw ReceiptCaptureSaveError.directCategoryUnavailable
                }
                category = !isIncome && QianjiFixedExpense.contains(resolved.wrappedName)
                    ? try catalog.managedOtherExpenseCategory(context: context)
                    : resolved
            } else {
                let record = QianjiReceiptCategorySelection.select(
                    from: catalog.categories,
                    bookID: receipt.bookID,
                    categoryID: receipt.categoryID,
                    income: isIncome
                )
                if let record {
                    let matched = try catalog.managedCategory(for: record, context: context)
                    category = !isIncome && QianjiFixedExpense.contains(matched.wrappedName)
                        ? try catalog.managedOtherExpenseCategory(context: context)
                        : matched
                } else if let id = receipt.categoryID, !isIncome,
                          catalog.record(bookID: receipt.bookID, categoryID: id)?.fixedExpenseName != nil {
                    category = try catalog.managedOtherExpenseCategory(context: context)
                } else {
                    throw ReceiptCaptureSaveError.catalogUnavailable
                }
            }
            guard category.income == isIncome else { throw ReceiptCaptureSaveError.categoryMismatch }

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
            transaction.income = isIncome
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
        if let merchant, let note, note.contains(merchant) { return note }
        return [merchant, note]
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

private enum ReceiptReviewReason {
    static func localizedReason(_ reason: String) -> String {
        let oneLine = reason
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        switch oneLine {
        case "PAYMENT_NOT_CONFIRMED": return "无法确认该笔交易已经成功"
        case "EXPENSE_NOT_CONFIRMED": return "无法确认这是支出"
        case "TRANSACTION_TYPE_NOT_CONFIRMED": return "无法确认这是收入还是支出"
        case "INCOME_NOT_CONFIRMED": return "无法确认这笔收入已到账"
        case "INCOME_NOT_SUPPORTED": return "当前识别服务暂不支持收入记账"
        case "SELF_TRANSFER_TRANSACTION": return "这是本人账户间的资金转账"
        case "CATEGORY_NOT_CONFIRMED": return "无法确认交易分类"
        case "CURRENCY_NOT_CONFIRMED": return "无法确认这是人民币交易"
        case "AMOUNT_NOT_VERIFIABLE": return "无法核实交易金额"
        case "MERCHANT_NOT_VERIFIABLE": return "无法核实交易对象"
        case "NOTE_NOT_VERIFIABLE": return "无法确认交易内容"
        case "DATE_NOT_VERIFIABLE": return "无法确认交易日期"
        case "MODEL_RESPONSE_INVALID": return "识别结果无效"
        default: return String(oneLine.prefix(120))
        }
    }
}
#endif
