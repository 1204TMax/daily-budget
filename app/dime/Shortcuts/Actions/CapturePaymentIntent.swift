import AppIntents
import Foundation

@available(iOS 16.0, *)
struct CapturePaymentIntent: AppIntent {
    static var title: LocalizedStringResource = "识别付款截图并记账"
    static var description = IntentDescription("把付款截图交给工作台的 DeepSeek Flash 视觉识别，再写入本机账本。")
    static var openAppWhenRun = false

    @Parameter(
        title: "付款截图",
        description: "从快捷指令的“截屏”动作传入图片。",
        supportedTypeIdentifiers: ["public.image"],
        requestValueDialog: IntentDialog("请传入付款截图。")
    )
    var screenshot: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("识别付款截图并记账") {
            \.$screenshot
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let imageData = screenshot.data
        guard !imageData.isEmpty else {
            let message = "无法读取付款截图，本次未处理或记账。"
            return .result(value: message, dialog: "\(message)")
        }

        let outcome = await ReceiptCapture.shared.capture(imageData: imageData, capturedAt: Date())
        return .result(value: outcome.message, dialog: "\(outcome.message)")
    }
}
