import Combine
import CoreData
import SwiftUI

/// Personal fork: an allowance is a spending plan, not the balance of a bank account.
@MainActor
struct DailyAllowanceView: View {
    @ObservedObject private var budgetStore = DailyBudgetStore.shared
    @ObservedObject private var incomeSavings = IncomeSavingsLedger.shared
    @Environment(\.managedObjectContext) private var context
    @ObservedObject private var qianjiMigration = QianjiMigration.shared
    @AppStorage("dailyMonthlyBudgetCents", store: UserDefaults.standard)
    private var monthlyBudgetCents: Int = 0
    @State private var now = Date()
    @State private var showSettings = false
    @State private var showCalculation = false
    @State private var showFixedFundingSettings = false

    let topEdge: CGFloat
    let bottomEdge: CGFloat
    let onShowLog: () -> Void
    let onShowInsights: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(now, formatter: Self.dayFormatter)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button { showSettings = true } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.title3)
                            .padding(12)
                            .background(Color.SecondaryBackground, in: Circle())
                    }
                    .accessibilityLabel("设置每日预算")
                }

                if let savings = budgetStore.result {
                    allowanceCard(savings.allowance)
                    savingsCards(savings)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("暂时无法计算额度", systemImage: "exclamationmark.circle")
                            .font(.headline)
                        Text(budgetStore.error ?? "正在读取账单和累计预算…")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        Button("查看账单", action: onShowLog)
                    }
                    .padding(22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.SecondaryBackground, in: RoundedRectangle(cornerRadius: 24))
                }

                HStack(spacing: 12) {
                    Button(action: onShowLog) {
                        Label("查看账单", systemImage: "list.bullet")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                    }
                    Button(action: onShowInsights) {
                        Label("收支分析", systemImage: "chart.bar")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                    }
                }
                .font(.subheadline.weight(.medium))
                .background(Color.SecondaryBackground, in: RoundedRectangle(cornerRadius: 18))

                if let message = qianjiMigration.error {
                    Text("钱迹导入未完成：\(message)").font(.footnote).foregroundColor(.red)
                }

            }
            .padding(.horizontal, 24)
            .padding(.top, topEdge + 20)
            .padding(.bottom, bottomEdge + 100)
        }
        .background(Color.PrimaryBackground)
        .sheet(isPresented: $showSettings) { DailyAllowanceSettingsView() }
        .sheet(isPresented: $showFixedFundingSettings) {
            FixedFundingSettingsView(ledger: incomeSavings)
        }
        .alert("今日额度怎么算", isPresented: $showCalculation) {
            Button("明白了", role: .cancel) {}
        } message: {
            Text(calculationMessage)
        }
        .onAppear { budgetStore.start(context: context) }
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) {
            now = $0
            budgetStore.refresh(now: $0)
            incomeSavings.refresh(now: $0)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            now = Date()
        }
    }

    private func allowanceCard(_ result: DailyAllowanceResult) -> some View {
        HStack(alignment: .bottom, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("今天已花")
                    .font(.caption)
                Text(Self.money(result.eligibleExpensesTodayCents))
                    .font(.system(size: 18, weight: .medium, design: .rounded))
                    .monospacedDigit()
            }
            .foregroundColor(.white.opacity(0.8))
            Text("/")
                .font(.system(size: 28, weight: .regular, design: .rounded))
                .foregroundColor(.white.opacity(0.55))
            VStack(alignment: .leading, spacing: 5) {
                Text(result.todayRemainingCents < 0 ? "今天已超支" : "今天还能花")
                    .font(.subheadline)
                    .foregroundColor(.white.opacity(0.85))
                Text(Self.money(result.todayRemainingCents.magnitude))
                    .font(.system(size: 40, weight: .semibold, design: .rounded))
                    .minimumScaleFactor(0.65)
                    .lineLimit(1)
                    .monospacedDigit()
                    .foregroundColor(.white)
                    .accessibilityIdentifier("todayRemainingAmount")
            }
            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            result.todayRemainingCents < 0
                ? Color(red: 0.60, green: 0.27, blue: 0.24)
                : Color(red: 0.15, green: 0.25, blue: 0.36),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .onTapGesture { showCalculation = true }
        .accessibilityHint("点按查看额度计算依据")
    }

    private func savingsCards(_ result: DailySavingsResult) -> some View {
        let fixedTargetCents = incomeSavings.fixedFundingTargetCents
        let fixedFundedCents = incomeSavings.fixedFundedCents
        let fixedProgress = min(1, Double(fixedFundedCents) / Double(fixedTargetCents))

        return VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label("省下来的", systemImage: "leaf")
                        .font(.headline)
                }
                Text(Self.money(min(result.savedThroughYesterdayCents, result.savedIncludingTodayCents)))
                    .font(.system(size: 36, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityIdentifier("cumulativeSavedAmount")
                Text("今天待结算 \(Self.money(result.todayUnusedCents))\n已累计的跨月保留")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundColor(Color(red: 0.16, green: 0.30, blue: 0.21))
            .background(Color(red: 0.88, green: 0.94, blue: 0.87), in: RoundedRectangle(cornerRadius: 22))

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 9) {
                    Label("存款", systemImage: "lock.shield")
                        .font(.subheadline.weight(.medium))
                    Text(incomeSavings.error == nil ? Self.money(incomeSavings.totalSavedCents) : "暂不可用")
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                        .accessibilityIdentifier("incomeSavingsAmount")
                }
                .padding(16)
                .frame(maxWidth: .infinity, minHeight: 115, alignment: .topLeading)
                .background(Color.SecondaryBackground, in: RoundedRectangle(cornerRadius: 20))

                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Label("固定支出", systemImage: "house")
                            .font(.subheadline.weight(.medium))
                        Spacer(minLength: 0)
                        Button { showFixedFundingSettings = true } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 13, weight: .medium))
                                .frame(width: 30, height: 30)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("编辑固定支出金额")
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(Self.yuanAmount(fixedTargetCents))
                            .font(.system(size: 15, weight: .medium, design: .rounded))
                            .foregroundColor(.secondary)
                        Text("/")
                            .font(.system(size: 20, weight: .regular, design: .rounded))
                            .foregroundColor(.secondary)
                        Text(incomeSavings.error == nil ? Self.yuanAmount(fixedFundedCents) : "—")
                            .font(.system(size: 28, weight: .semibold, design: .rounded))
                            .minimumScaleFactor(0.65)
                    }
                    .monospacedDigit()
                    .lineLimit(1)
                    .accessibilityIdentifier("fixedBudgetFundingAmounts")
                    ProgressView(value: fixedProgress)
                        .tint(.accentColor)
                }
                .padding(16)
                .frame(maxWidth: .infinity, minHeight: 115, alignment: .topLeading)
                .background(Color.SecondaryBackground, in: RoundedRectangle(cornerRadius: 20))
            }
        }
    }

    private var calculationMessage: String {
        guard let savings = budgetStore.result else { return "请先检查账单和累计记录。" }
        let result = savings.allowance
        return """
        本月日常预算：\(Self.money(monthlyBudgetCents))
        今天之前已花：\(Self.money(result.eligibleExpensesBeforeTodayCents))
        本月剩余天数：\(result.daysRemainingIncludingToday)天（含今天）

        扣除已分出的日额度后，把未分配预算平均分给剩余天数，得到今日额度 \(Self.money(result.todayStartingCents))，再扣今天已花。

        每天0点结算前一天，累计不因跨月清零；补记或删除旧账会重算，超支先抵扣累计，最低显示0。未覆盖的缺口压缩未来日常额度。
        """
    }

    private static let dayFormatter: DateFormatter = {
        let value = DateFormatter()
        value.locale = Locale(identifier: "zh_CN")
        value.timeZone = TimeZone(identifier: "Asia/Shanghai")
        value.dateFormat = "M月d日 EEEE"
        return value
    }()

    private static func money<T: BinaryInteger>(_ cents: T) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.numberStyle = .currency
        formatter.currencyCode = "CNY"
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSDecimalNumber(string: String(cents)).dividing(by: 100)) ?? "金额不可用"
    }

    private static func yuanAmount(_ cents: Int64) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSDecimalNumber(value: cents).dividing(by: 100)) ?? "金额不可用"
    }
}

@MainActor
struct DailyAllowanceInlineBalance: View {
    @ObservedObject private var store = DailyBudgetStore.shared
    @Environment(\.managedObjectContext) private var context

    var body: some View {
        Group {
            if let allowance = store.result?.allowance {
                Text("今天还能花 \(money(allowance.todayRemainingCents))")
                    .foregroundColor(allowance.todayRemainingCents < 0 ? .red : .secondary)
            } else {
                Text(store.error == nil ? "额度计算中…" : "额度暂不可用")
                    .foregroundColor(.secondary)
            }
        }
        .font(.system(size: 11, weight: .medium, design: .rounded))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .accessibilityIdentifier("entryTodayRemainingAmount")
        .onAppear { store.start(context: context) }
    }

    private func money(_ cents: Int64) -> String {
        let sign = cents < 0 ? "−" : ""
        return "\(sign)¥\(cents.magnitude / 100).\(String(format: "%02llu", cents.magnitude % 100))"
    }
}

@MainActor
private struct FixedFundingSettingsView: View {
    @ObservedObject var ledger: IncomeSavingsLedger
    @Environment(\.dismiss) private var dismiss
    @State private var amount = ""
    @State private var error: String?

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("每月固定支出（元）")) {
                    TextField("例如 3000", text: $amount)
                        .keyboardType(.decimalPad)
                    Text("从本月开始，以后每月沿用。新金额从下次新收入日的预留生效，已经预留的金额保留。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                if let error { Text(error).foregroundColor(.red) }
            }
            .navigationTitle("下月固定支出")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: save) }
            }
            .onAppear {
                amount = NSDecimalNumber(value: ledger.fixedFundingTargetCents).dividing(by: 100).stringValue
            }
        }
    }

    private func save() {
        let text = amount.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.range(of: #"^[0-9]{1,8}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
              let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")), value > 0 else {
            error = "请输入大于0的金额，最多保留两位小数。"
            return
        }
        do {
            try ledger.setFixedFundingTarget(cents: NSDecimalNumber(decimal: value * 100).int64Value)
            dismiss()
        } catch {
            self.error = "金额未能保存，请重试。原设置已保留。"
        }
    }
}

struct DailyAllowanceSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("dailyMonthlyBudgetCents", store: UserDefaults.standard)
    private var monthlyBudgetCents: Int = 0
    @AppStorage("dailyExcludedCategories", store: UserDefaults.standard)
    private var excludedCategories = "ai,住房,水电煤,话费网费,社保,Rent,Utilities"
    @State private var amount = ""
    @State private var categories = ""
    @State private var error: String?

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("日常消费")) {
                    TextField("每月日常预算（元）", text: $amount)
                        .keyboardType(.decimalPad)
                    Text("预算金额是初始值，请按实际情况修改。房租、水电、话费、社保等固定账单另外预留，不包含在这里。")
                        .font(.footnote).foregroundColor(.secondary)
                }
                Section(header: Text("不扣日常预算的分类")) {
                    TextField("分类名称，用逗号分隔", text: $categories)
                    Text("请与账本分类名称一致。记下工作成本和固定账单时，仍会正常保留账单。")
                        .font(.footnote).foregroundColor(.secondary)
                }
                if let error = error {
                    Section { Text(error).foregroundColor(.red) }
                }
            }
            .navigationTitle("每日预算设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: save) }
            }
            .onAppear {
                amount = NSDecimalNumber(value: monthlyBudgetCents).dividing(by: 100).stringValue
                categories = excludedCategories
            }
        }
    }

    private func save() {
        let cleaned = amount.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.range(of: #"^[0-9]{1,8}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
              let decimal = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")),
              decimal >= 0, decimal <= 10_000_000 else {
            error = "请输入0到10000000元之间的有效预算。"
            return
        }
        var scaled = decimal * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        guard scaled == rounded else {
            error = "预算最多保留两位小数。"
            return
        }
        monthlyBudgetCents = NSDecimalNumber(decimal: rounded).intValue
        excludedCategories = categories.replacingOccurrences(of: "，", with: ",")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: ",")
        DailyBudgetStore.shared.refresh()
        dismiss()
    }
}
