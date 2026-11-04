import SwiftUI

struct HubIncomeSummaryView: View {
    @ObservedObject var client: HubIncomeClient
    @State private var showingConnection = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("应用收益")
                    .font(.system(.headline, design: .rounded).weight(.semibold))
                    .foregroundColor(Color.PrimaryText)

                Spacer(minLength: 8)

                if client.isAuthenticated {
                    Button {
                        Task { await client.refresh() }
                    } label: {
                        if client.isRefreshing {
                            ProgressView()
                                .frame(width: 30, height: 30)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .frame(width: 30, height: 30)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(client.isRefreshing)
                    .accessibilityLabel("刷新收益")
                }

                Button {
                    showingConnection = true
                } label: {
                    Label(
                        client.isAuthenticated ? "连接设置" : "连接 工作台",
                        systemImage: client.isAuthenticated ? "person.crop.circle.badge.checkmark" : "link"
                    )
                    .font(.system(.subheadline, design: .rounded).weight(.medium))
                }
                .buttonStyle(.bordered)
            }

            if client.isAuthenticated {
                Text("应用报表收益，已扣平台分成；工作成本、税费另算。")
                    .font(.system(.caption, design: .rounded))
                    .foregroundColor(Color.SubtitleText)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 0) {
                    ForEach(HubIncomeApp.allCases) { app in
                        incomeRow(client.reports[app] ?? .missing(app: app))
                        if app != HubIncomeApp.allCases.last {
                            Divider()
                        }
                    }
                }
            } else if let error = client.connectionError {
                Text(error)
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundColor(Color.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .background(Color.SettingsBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .sheet(isPresented: $showingConnection) {
            HubConnectionView(client: client)
        }
        .task {
            if client.isAuthenticated && client.reports.isEmpty {
                await client.refresh()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            if client.isAuthenticated { Task { await client.refresh() } }
        }
    }

    private func incomeRow(_ report: HubIncomeReport) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(report.app.title)
                    .font(.system(.body, design: .rounded).weight(.semibold))
                    .foregroundColor(Color.PrimaryText)
                Text(report.dataDateAndStateText)
                    .font(.system(.caption, design: .rounded))
                    .foregroundColor(Color.SubtitleText)
            }

            Spacer(minLength: 8)

            Text(report.amountText)
                .font(.system(.body, design: .rounded).weight(.semibold))
                .foregroundColor(report.state == .reported ? Color.PrimaryText : Color.SubtitleText)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }
}

struct HubConnectionView: View {
    @ObservedObject var client: HubIncomeClient
    @Environment(\.dismiss) private var dismiss

    @State private var password = ""
    @State private var isSubmitting = false

    var body: some View {
        NavigationView {
            VStack(alignment: .leading, spacing: 18) {
                if client.isAuthenticated {
                    connectedContent
                } else {
                    loginContent
                }
                Spacer(minLength: 0)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.SettingsBackground)
            .navigationTitle("连接 工作台")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") {
                        password = ""
                        dismiss()
                    }
                }
            }
        }
    }

    private var loginContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("连接后，可以查看应用收益、同步钱迹分类，并使用一键截图记账。")
                .font(.system(.body, design: .rounded))
                .foregroundColor(Color.PrimaryText)
                .fixedSize(horizontal: false, vertical: true)

            SecureField("工作台 密码", text: $password)
                .textContentType(.password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit(connect)
                .padding(13)
                .background(Color.white.opacity(0.75), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Text("报表收益不代表实际到账。预算仍按生活额度计算。密码不保存，安全会话保存在本机钥匙串。")
                .font(.system(.caption, design: .rounded))
                .foregroundColor(Color.SubtitleText)
                .fixedSize(horizontal: false, vertical: true)

            if let message = client.connectionError {
                Text(message)
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button(action: connect) {
                HStack(spacing: 8) {
                    if isSubmitting { ProgressView().controlSize(.small) }
                    Text(isSubmitting ? "正在连接…" : "登录并连接")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(password.isEmpty || isSubmitting)
        }
    }

    private var connectedContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("已连接 工作台", systemImage: "checkmark.circle.fill")
                .font(.system(.headline, design: .rounded).weight(.semibold))
                .foregroundColor(Color.IncomeGreen)

            Text("退出连接后，将清除本机登录状态，并暂停截图识别。")
                .font(.system(.body, design: .rounded))
                .foregroundColor(Color.PrimaryText)
                .fixedSize(horizontal: false, vertical: true)

            Text("连接会同时更新钱迹分类，并为快捷指令保存仅用于收益、分类和截图识别的安全会话。")
                .font(.footnote).foregroundColor(Color.SubtitleText)
            if let error = client.categorySyncError {
                Text(error).font(.footnote).foregroundColor(.red)
            }
            if let error = client.mobileSessionError {
                Text(error).font(.footnote).foregroundColor(.red)
            }
            if let error = client.connectionError {
                Text(error).font(.footnote).foregroundColor(.red)
            }

            NavigationLink("设置一键截图记账") { ReceiptCaptureSetupView() }

            Button(role: .destructive) {
                Task {
                    await client.logout()
                    password = ""
                    if !client.isAuthenticated { dismiss() }
                }
            } label: {
                Text("退出连接")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }

    private func connect() {
        guard !password.isEmpty, !isSubmitting else { return }
        let submittedPassword = password
        password = ""
        isSubmitting = true

        Task {
            await client.login(password: submittedPassword)
            isSubmitting = false
            if client.isAuthenticated {
                dismiss()
            }
        }
    }
}
