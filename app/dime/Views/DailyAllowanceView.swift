import Combine
import CoreData
import SwiftUI

/// Personal fork: an allowance is a spending plan, not the balance of a bank account.
@MainActor
struct DailyAllowanceView: View {
    @ObservedObject private var budgetStore = DailyBudgetStore.shared
    @ObservedObject private var incomeSavings = IncomeSavingsLedger.shared
    @Environment(\.managedObjectContext) private var context
    @FetchRequest(entity: NSEntityDescription.entity(forEntityName: "QianjiImportMetadata", in: DataController.shared.container.viewContext)!, sortDescriptors: [NSSortDescriptor(key: "generatedAt", ascending: false)])
    private var qianjiMetadata: FetchedResults<NSManagedObject>
    @ObservedObject private var qianjiMigration = QianjiMigration.shared
    @State private var showQianjiHistory = false
    @AppStorage("dailyMonthlyBudgetCents", store: UserDefaults.standard)
    private var monthlyBudgetCents: Int = 0
    @State private var now = Date()
    @State private var showSettings = false
    @State private var showCalculation = false
    @EnvironmentObject private var hubClient: HubIncomeClient

    let topEdge: CGFloat
    let bottomEdge: CGFloat
    let onAdd: () -> Void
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
                        Text("每天心里有数")
                            .font(.system(size: 28, weight: .semibold, design: .rounded))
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
                    detailsCard(savings.allowance)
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

                if let metadata = qianjiMetadata.first {
                    Button { showQianjiHistory = true } label: {
                        HStack {
                            Image(systemName: "books.vertical")
                            Text("钱迹全部历史")
                            Spacer()
                            Text("\((metadata.value(forKey: "recordCount") as? NSNumber)?.int64Value ?? 0) 条")
                            Image(systemName: "chevron.right")
                        }
                        .font(.subheadline.weight(.medium))
                        .padding(16)
                        .background(Color.SecondaryBackground, in: RoundedRectangle(cornerRadius: 16))
                    }
                }
                if let message = qianjiMigration.error {
                    Text("钱迹导入未完成：\(message)").font(.footnote).foregroundColor(.red)
                }
                DisclosureGroup("查看应用收益来源") {
                    HubIncomeSummaryView(client: hubClient)
                }
                .font(.subheadline)

                Text("以上是预算分账，不是银行卡余额。固定支出和存款单独保留，不补贴日常花费。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 24)
            .padding(.top, topEdge + 20)
            .padding(.bottom, bottomEdge + 100)
        }
        .background(Color.PrimaryBackground)
        .sheet(isPresented: $showSettings) { DailyAllowanceSettingsView() }
        .sheet(isPresented: $showQianjiHistory) {
            NavigationView {
                QianjiHistoryView()
                    .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("关闭") { showQianjiHistory = false } } }
            }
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
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(result.todayStartingCents < 0 ? "今日额度不足" : (result.todayRemainingCents < 0 ? "今天已超支" : "今天还能花"))
                    .font(.headline)
                Spacer()
                Button { showCalculation = true } label: {
                    Image(systemName: "questionmark.circle")
                        .font(.title3)
                        .padding(4)
                }
                .accessibilityLabel("查看今日额度计算依据")
            }
            .foregroundColor(.white.opacity(0.85))
            Text((result.todayStartingCents < 0 ? "缺口 " : "") + Self.money(result.todayRemainingCents.magnitude))
                .font(.system(size: 48, weight: .semibold, design: .rounded))
                .minimumScaleFactor(0.65)
                .lineLimit(1)
                .foregroundColor(.white)
                .accessibilityIdentifier("todayRemainingAmount")
            Text("每日结余单独累计，不重复分配")
                .font(.caption)
                .foregroundColor(.white.opacity(0.75))
            HStack {
                Text("今天已花 \(Self.money(result.eligibleExpensesTodayCents))")
                Spacer()
                if let tomorrow = result.tomorrowStartingCents {
                    Text(tomorrow < 0 ? "明天需调整预算" : "明天预计 \(Self.money(tomorrow))")
                } else {
                    Text("明天进入新月份")
                }
            }
            .font(.caption)
            .foregroundColor(.white.opacity(0.8))
            Button(action: onAdd) {
                Label("记一笔", systemImage: "plus")
                    .font(.headline)
                    .foregroundColor(Color(red: 0.15, green: 0.22, blue: 0.35))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(.white, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .padding(24)
        .background(
            result.todayRemainingCents < 0
                ? Color(red: 0.60, green: 0.27, blue: 0.24)
                : Color(red: 0.15, green: 0.25, blue: 0.36),
            in: RoundedRectangle(cornerRadius: 26, style: .continuous)
        )
    }

    private func savingsCards(_ result: DailySavingsResult) -> some View {
        let fixedTargetCents = incomeSavings.fixedFundingTargetCents
        let fixedFundedCents = incomeSavings.fixedFundedCents
        let fixedProgress = Double(fixedFundedCents) / Double(fixedTargetCents)

        return VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label("省下来的", systemImage: "leaf")
                        .font(.headline)
                    Spacer()
                    Text("一直累计")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Text(Self.money(min(result.savedThroughYesterdayCents, result.savedIncludingTodayCents)))
                    .font(.system(size: 36, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityIdentifier("cumulativeSavedAmount")
                Text("今天待结算 \(Self.money(result.todayUnusedCents))，0点计入。\n已累计的跨月保留，补记旧账会重算。")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if result.shortfallCents > 0 {
                    Text("累计已用完，未覆盖支出会从以后的日常额度中扣除。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundColor(Color(red: 0.16, green: 0.30, blue: 0.21))
            .background(Color(red: 0.88, green: 0.94, blue: 0.87), in: RoundedRectangle(cornerRadius: 22))

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 9) {
                    Label("存款", systemImage: "lock.shield")
                        .font(.subheadline.weight(.medium))
                    Text(incomeSavings.error != nil ? "暂不可用" : (incomeSavings.lastIncomeDay == nil && incomeSavings.pendingDaysCount > 0 ? "待更新" : Self.money(incomeSavings.totalSavedCents)))
                        .font(.system(size: 23, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                        .accessibilityIdentifier("incomeSavingsAmount")
                    Text("启用后收入的50%")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    if incomeSavings.pendingDaysCount > 0 {
                        Text("部分收益尚未更新")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    if let message = incomeSavings.error {
                        Text(message).font(.caption2).foregroundColor(.red)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, minHeight: 145, alignment: .topLeading)
                .background(Color.SecondaryBackground, in: RoundedRectangle(cornerRadius: 20))

                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Label("固定支出", systemImage: "house")
                            .font(.subheadline.weight(.medium))
                        Spacer(minLength: 2)
                        Text(incomeSavings.fixedTargetMonthText)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    Text("下个月的固定支出")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(incomeSavings.error == nil ? "\(Self.yuanAmount(fixedTargetCents)) / \(Self.yuanAmount(fixedFundedCents))" : "暂不可用")
                        .font(.system(size: 23, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .accessibilityIdentifier("fixedBudgetFundingAmounts")
                    Text("目标 / 已存（元）")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    ProgressView(value: fixedProgress)
                        .tint(.accentColor)
                    Text(incomeSavings.fixedTodayPending
                         ? "今日收益待更新"
                         : "今日存入\(Self.money(incomeSavings.fixedFundedTodayCents))")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                .padding(16)
                .frame(maxWidth: .infinity, minHeight: 145, alignment: .topLeading)
                .background(Color.SecondaryBackground, in: RoundedRectangle(cornerRadius: 20))
            }
        }
    }

    private func detailsCard(_ result: DailyAllowanceResult) -> some View {
        let spent = result.eligibleExpensesBeforeTodayCents + result.eligibleExpensesTodayCents
        let remaining = Int64(monthlyBudgetCents) - spent
        return VStack(spacing: 15) {
            detailRow("本月日常预算", Self.money(Int64(monthlyBudgetCents)))
            detailRow("本月日常已花", Self.money(spent))
            Divider()
            detailRow(remaining < 0 ? "本月已超支" : "本月未花（含已省下）", Self.money(remaining.magnitude))
            Text("还剩 \(result.daysRemainingIncludingToday) 天，没花完的日额度进入“省下来的”，不会再分给后面的日子。")
                .font(.footnote)
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(20)
        .background(Color.SecondaryBackground, in: RoundedRectangle(cornerRadius: 22))
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundColor(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(.subheadline)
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
