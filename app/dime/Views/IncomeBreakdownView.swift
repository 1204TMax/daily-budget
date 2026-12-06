import SwiftUI

@MainActor
struct IncomeBreakdownView: View {
    let day: String
    let usedForToday: Bool

    @EnvironmentObject var client: HubIncomeClient
    @ObservedObject private var budgetStore = DailyBudgetStore.shared
    @Environment(\.dismiss) private var dismiss

    private var snapshot: HubIncomeDaySnapshot {
        client.daySnapshot(for: day)
    }

    private var recordedIncomeCents: Int64 {
        budgetStore.recordedIncomeCents(forSourceDay: day)
    }

    private var totalCents: Int64? {
        guard let productIncome = snapshot.totalCents else { return nil }
        let (total, overflow) = productIncome.addingReportingOverflow(recordedIncomeCents)
        return overflow ? nil : total
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if usedForToday, let result = budgetStore.incomeResult, let totals = budgetStore.reconciliation {
                        reconciliationCard(totals, result: result)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("收益日期  \(day)")
                            .font(.system(.headline, design: .rounded).weight(.semibold))
                            .foregroundColor(Color.PrimaryText)
                        Text(usedForToday ? "这期收益用于今天的预算。" : "这期收益用于明天的预算。")
                            .font(.system(.subheadline, design: .rounded))
                            .foregroundColor(Color.SubtitleText)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if !client.isAuthenticated {
                        statusMessage("请先连接工作台，再查看应用收入。", symbol: "link")
                    } else if client.refreshingDays.contains(day) && !client.hasLoadedDay(day) {
                        statusMessage("正在读取这一天的应用日报…", symbol: "arrow.clockwise")
                    } else if snapshot.reports.values.contains(where: { $0.state == .failed }) {
                        statusMessage("部分应用日报读取失败，可以重试。", symbol: "exclamationmark.arrow.circlepath")
                    }

                    VStack(spacing: 0) {
                        ForEach(HubIncomeApp.allCases) { app in
                            incomeRow(snapshot.reports[app] ?? .missing(app: app, reportDate: day))
                            if app != HubIncomeApp.allCases.last {
                                Divider().padding(.leading, 16)
                            }
                        }
                    }
                    .background(Color.white.opacity(0.8), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    if recordedIncomeCents > 0 {
                        HStack {
                            Text("账本收入")
                                .font(.system(.body, design: .rounded).weight(.semibold))
                            Spacer(minLength: 8)
                            Text(moneyText(cents: recordedIncomeCents))
                                .font(.system(.body, design: .rounded).weight(.semibold))
                                .monospacedDigit()
                        }
                        .foregroundColor(Color.PrimaryText)
                        .padding(16)
                        .background(Color.white.opacity(0.8), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }

                    if let totalCents {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text("当日合计")
                                        .font(.system(.subheadline, design: .rounded).weight(.medium))
                                        .foregroundColor(Color.SubtitleText)
                                    if !snapshot.isComplete {
                                        Text("按已发布金额计算")
                                            .font(.system(.caption, design: .rounded))
                                            .foregroundColor(Color.SubtitleText)
                                    }
                                }
                                Spacer(minLength: 8)
                                Text(moneyText(cents: totalCents))
                                    .font(.system(.title3, design: .rounded).weight(.semibold))
                                    .foregroundColor(Color.PrimaryText)
                                    .monospacedDigit()
                            }
                            if let refund = snapshot.totalRefundCents, refund > 0 {
                                Text("此处合计为净收入，已反映退款对开发者所得的影响。")
                                    .font(.system(.caption, design: .rounded))
                                    .foregroundColor(Color.SubtitleText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(16)
                        .background(Color.white.opacity(0.8), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    } else {
                        Text("合计金额超出可显示范围")
                            .font(.system(.subheadline, design: .rounded))
                            .foregroundColor(Color.SubtitleText)
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.white.opacity(0.8), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }

                    if client.isAuthenticated {
                        Button {
                            Task { await client.refresh(day: day) }
                        } label: {
                            HStack(spacing: 8) {
                                if client.refreshingDays.contains(day) {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                }
                                Text(client.refreshingDays.contains(day) ? "正在读取…" : "重试读取")
                            }
                            .font(.system(.subheadline, design: .rounded).weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                        }
                        .buttonStyle(.bordered)
                        .disabled(client.refreshingDays.contains(day))
                        .accessibilityLabel("重试读取 \(day) 收入")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 28)
            }
            .background(Color.SettingsBackground)
            .refreshable {
                await client.refresh(day: day)
            }
            .navigationTitle("收入明细")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .task {
            if client.isAuthenticated && !client.hasLoadedDay(day) {
                await client.refresh(day: day)
            }
        }
    }

    private func reconciliationCard(_ totals: IncomeBudgetReconciliation, result: IncomeDailyBudgetResult) -> some View {
        let missingDays = result.days.filter { $0.incomeStatus == .pending }.count

        return VStack(alignment: .leading, spacing: 10) {
            Text("累计对账")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 3) {
                Text("预算日 \(result.switchBudgetDay) 至 \(result.throughBudgetDay)")
                if let first = result.days.first {
                    Text("工作台收益日 \(first.sourceDay) 至 \(result.today.sourceDay)")
                }
                if missingDays > 0 {
                    Text("有 \(missingDays) 天的收益未齐，暂按已发布金额计算。")
                }
            }
            .font(.footnote)
            .foregroundColor(Color.SubtitleText)

            reconciliationRow("计入预算的累计收入", totals.incomeCents)
            reconciliationRow("实际消费", totals.spentCents)
            Divider()
            reconciliationRow("剩余", totals.remainingCents, emphasized: true)
            reconciliationRow("存款累计", totals.depositCents)
            reconciliationRow("固定开销余额", totals.fixedBalanceCents)
            if totals.monthCloseTransferCents > 0 {
                reconciliationRow("其中月末从存款补入", totals.monthCloseTransferCents)
            }
            reconciliationRow("累计省下", totals.savedCents)
        }
        .foregroundColor(Color.PrimaryText)
        .padding(16)
        .background(Color.white.opacity(0.8), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func reconciliationRow(_ label: String, _ cents: Int64, emphasized: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
            Spacer(minLength: 8)
            Text(moneyText(cents: cents))
                .monospacedDigit()
        }
        .font(emphasized ? .body.weight(.semibold) : .subheadline)
        .accessibilityElement(children: .combine)
    }

    private func incomeRow(_ report: HubIncomeReport) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(report.app.title)
                    .font(.system(.body, design: .rounded).weight(.semibold))
                    .foregroundColor(Color.PrimaryText)
                Text(dateAndStateText(for: report))
                    .font(.system(.caption, design: .rounded))
                    .foregroundColor(Color.SubtitleText)
                    .fixedSize(horizontal: false, vertical: true)
                if report.refundState == .reported, let refund = report.refundCents, refund > 0 {
                    Text("顾客退款 \(moneyText(cents: refund))")
                        .font(.system(.caption, design: .rounded))
                        .foregroundColor(Color.SubtitleText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if report.state == .reported, report.dataDate != nil, report.dataDate != day {
                    Text("收入日期与查看日期不同，不计入合计。")
                        .font(.system(.caption2, design: .rounded))
                        .foregroundColor(Color.AlertRed)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 8)

            Text(amountText(for: report))
                .font(.system(.body, design: .rounded).weight(.semibold))
                .foregroundColor(report.state == .reported ? Color.PrimaryText : Color.SubtitleText)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 15)
        .accessibilityElement(children: .combine)
    }

    private func dateAndStateText(for report: HubIncomeReport) -> String {
        switch report.state {
        case .reported:
            return "数据日期：\(report.dataDate ?? "未确认") · 已发布"
        case .pending:
            return "请求日期：\(day) · 待发布"
        case .unavailable:
            return "请求日期：\(day) · 暂不可用"
        case .missing:
            return "请求日期：\(day) · 暂无数据"
        case .unknown:
            return "请求日期：\(day) · 状态未知"
        case .failed:
            return "请求日期：\(day) · 读取失败"
        }
    }

    private func amountText(for report: HubIncomeReport) -> String {
        switch report.state {
        case .reported:
            return report.amountWithoutCurrencySymbolText
        case .pending:
            return "待发布"
        case .unavailable:
            return "暂不可用"
        case .missing:
            return "暂无数据"
        case .unknown:
            return "状态未知"
        case .failed:
            return "读取失败"
        }
    }

    private func statusMessage(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.system(.subheadline, design: .rounded))
            .foregroundColor(Color.SubtitleText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.65), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func moneyText(cents: Int64) -> String {
        let amount = Decimal(cents) / Decimal(100)
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSDecimalNumber(decimal: amount)) ?? "金额不可用"
    }
}
