import SwiftUI

struct ReceiptCaptureSetupView: View {
    private let steps: [(title: String, detail: String)] = [
        ("添加“截屏”", "在 iPhone 的“快捷指令”App 中新建一个快捷指令，先添加系统动作“截屏”。"),
        ("识别并记账", "添加本 App 的“识别收支截图并记账”动作，把上一步的截图作为输入。"),
        ("显示结果通知", "添加“显示通知”动作，通知内容选择上一步返回的结果文字。"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("付款截图记账")
                    .font(.system(.title2, design: .rounded).weight(.semibold))

                Text("识别前要先连接工作台，或在“设置 > 截图识别”保存自己的 DeepSeek 密钥。先在快捷指令中按顺序添加以下动作。识别成功会自动写入本机账本；无法确认的信息会明确提示且不入账。")
                    .font(.system(.body, design: .rounded))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { item in
                        let index = item.offset
                        let step = item.element
                        HStack(alignment: .top, spacing: 12) {
                            Text("\(index + 1)")
                                .font(.system(.subheadline, design: .rounded).weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                                .background(Color.accentColor, in: Circle())

                            VStack(alignment: .leading, spacing: 5) {
                                Text(step.title)
                                    .font(.system(.body, design: .rounded).weight(.semibold))
                                Text(step.detail)
                                    .font(.system(.subheadline, design: .rounded))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                VStack(alignment: .leading, spacing: 8) {
                    Label("绑定左侧操作按钮", systemImage: "hand.tap")
                        .font(.system(.headline, design: .rounded).weight(.semibold))
                    Text("打开“设置”>“操作按钮”>“快捷指令”，选择刚创建的快捷指令。付款完成后长按 iPhone 左侧操作按钮即可运行。")
                        .font(.system(.subheadline, design: .rounded))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                Text("使用快捷指令时，识别由 DeepSeek Flash 完成。默认经工作台转发，工作台只缓存识别结果；若已在“设置 > 截图识别”保存自己的 DeepSeek 密钥，识别改由本机直接请求 DeepSeek，截图不经过工作台。")
                    .font(.system(.caption, design: .rounded))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text("识别到明确的付款来源和交易编号时，可跨截图去重；未识别到编号时，只能拦截相同截图重复。")
                    .font(.system(.caption, design: .rounded))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .navigationTitle("付款截图记账")
        .navigationBarTitleDisplayMode(.inline)
        .background(Color(.systemGroupedBackground))
    }
}
