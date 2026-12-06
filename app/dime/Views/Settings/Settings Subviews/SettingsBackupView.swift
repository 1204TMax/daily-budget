import SwiftUI

/// Personal fork: daily ledger backup to the user's own hub server, with an
/// explicit restore flow guarded by a destructive-confirmation dialog.
@MainActor
struct SettingsBackupView: View {
    @ObservedObject private var scheduler = BackupScheduler.shared
    @State private var backups: [DeviceBackupClient.BackupListItem] = []
    @State private var isRefreshingList = false
    @State private var isRestoring = false
    @State private var pendingRestore: DeviceBackupClient.BackupListItem?
    @State private var restoreFinished = false
    @State private var listError: String?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            statusSection
            actionsSection
            restoreSection
            notesSection
        }
        .navigationTitle("数据备份")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { Task { await refreshList() } }
        .confirmationDialog(
            "用这份备份覆盖本机数据？",
            isPresented: Binding(get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } }),
            titleVisibility: .visible
        ) {
            Button("覆盖本机数据", role: .destructive, action: runRestore)
            Button("取消", role: .cancel) { pendingRestore = nil }
        } message: {
            Text("本机现有的账单、预算与备份设置会被备份内容替换，且无法撤销。")
        }
        .alert("恢复完成", isPresented: Binding(get: { restoreFinished }, set: { if !$0 { restoreFinished = false } })) {
            Button("退出 App", role: .destructive) { exit(0) }
            Button("稍后自行退出", role: .cancel) {}
        } message: {
            Text("数据已还原到所选备份。请完全退出并重新打开 App 后再继续使用。")
        }
    }

    private var statusSection: some View {
        Section(header: Text("备份状态")) {
            HStack {
                Text("上次备份")
                Spacer()
                Text(lastBackupText).foregroundColor(.secondary)
            }
            if let result = scheduler.lastResultText {
                Text(result).font(.footnote).foregroundColor(resultColor)
            }
            if scheduler.needsReconnect {
                Text("请回到「设置 → 连接工作台」重新登录一次，登录后新凭证会自动获得备份权限。")
                    .font(.footnote).foregroundColor(.orange)
            }
        }
    }

    private var actionsSection: some View {
        Section(header: Text("上传")) {
            Button {
                Task { await scheduler.runBackup(manual: true); await refreshList() }
            } label: {
                HStack {
                    Text("立即备份")
                    Spacer()
                    if scheduler.isRunning { ProgressView() }
                }
            }
            .disabled(scheduler.isRunning)
            Toggle("每天自动备份", isOn: Binding(
                get: { scheduler.autoEnabled },
                set: { scheduler.autoEnabled = $0 }
            ))
            Text("每天首次打开 App 时自动上传一次；未能联网的日子会在下次打开时补上。")
                .font(.footnote).foregroundColor(.secondary)
        }
    }

    private var restoreSection: some View {
        Section(header: Text("恢复到本机"), footer: Text("恢复会用所选备份整体替换本机数据。")) {
            if backups.isEmpty {
                Text(listError ?? "暂无服务器备份").foregroundColor(.secondary)
            } else {
                ForEach(backups) { item in
                    Button {
                        pendingRestore = item
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(Self.dateText(item.createdAt))
                                .font(.system(size: 15, weight: .medium))
                                .foregroundColor(.primary)
                            Text(detailText(item))
                                .font(.footnote)
                                .foregroundColor(.secondary)
                        }
                    }
                    .disabled(isRestoring)
                }
            }
            if isRestoring {
                HStack { ProgressView(); Text("正在恢复…") }.foregroundColor(.secondary)
            }
            Button("刷新列表") { Task { await refreshList() } }
                .disabled(isRefreshingList)
        }
    }

    private var notesSection: some View {
        Section(footer: Text("备份以明文保存在你的工作台服务器（\(HubConfiguration.host)），传输使用 HTTPS。服务器只保留每台设备最近 7 份，每天最多上传 4 次。钥匙串里的登录凭证不会备份。")) {
            EmptyView()
        }
    }

    // MARK: - Actions

    private func refreshList() async {
        isRefreshingList = true
        defer { isRefreshingList = false }
        listError = nil
        do {
            backups = try await DeviceBackupClient().list()
        } catch {
            let failure = (error as? LocalizedError)?.errorDescription
            if (error as? DeviceBackupClient.ClientError) == .sessionMissing {
                listError = nil
                backups = []
            } else {
                listError = failure ?? "暂时无法获取备份列表"
            }
        }
    }

    private func runRestore() {
        guard let target = pendingRestore else { return }
        pendingRestore = nil
        isRestoring = true
        Task {
            defer { isRestoring = false }
            do {
                let (data, _) = try await DeviceBackupClient().download(id: target.id)
                let (manifest, files) = try DeviceBackup.unpack(data)
                try DeviceBackup.apply(
                    entries: files,
                    container: DataController.shared.container
                )
                scheduler.recordResult("已从备份 \(Self.dateText(target.createdAt)) 恢复（账单 \(manifest.transactions) 笔）")
                restoreFinished = true
            } catch {
                scheduler.recordResult((error as? LocalizedError)?.errorDescription ?? "恢复未完成，原有数据已保留。")
            }
        }
    }

    // MARK: - Formatting

    private var lastBackupText: String {
        guard let date = scheduler.lastBackupDate else { return "还没有备份" }
        return Self.dateText(date)
    }

    private var resultColor: Color {
        scheduler.needsReconnect ? .orange : .secondary
    }

    private static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }

    private func detailText(_ item: DeviceBackupClient.BackupListItem) -> String {
        var parts = [ByteCountFormatter.string(fromByteCount: Int64(item.sizeBytes), countStyle: .file)]
        if let meta = item.meta {
            parts.append("账单 \(meta.transactions)")
            parts.append("源记录 \(meta.sourceRecords)")
            parts.append("v\(meta.appVersion)")
        }
        return parts.joined(separator: " · ")
    }
}
