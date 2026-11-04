import Combine
import CoreData
import SwiftUI
import WidgetKit

/// Personal fork: an allowance is a spending plan, not the balance of a bank account.
struct DailyAllowanceView: View {
    @FetchRequest(sortDescriptors: [NSSortDescriptor(keyPath: \Transaction.date, ascending: false)])
    private var transactions: FetchedResults<Transaction>
    @FetchRequest(entity: NSEntityDescription.entity(forEntityName: "QianjiSourceRecord", in: DataController.shared.container.viewContext)!, sortDescriptors: [NSSortDescriptor(key: "occurredAt", ascending: false)])
    private var qianjiSourceRecords: FetchedResults<NSManagedObject>
    @FetchRequest(entity: NSEntityDescription.entity(forEntityName: "QianjiImportMetadata", in: DataController.shared.container.viewContext)!, sortDescriptors: [NSSortDescriptor(key: "generatedAt", ascending: false)])
    private var qianjiMetadata: FetchedResults<NSManagedObject>
    @ObservedObject private var qianjiMigration = QianjiMigration.shared
    @State private var showQianjiHistory = false
    @AppStorage("dailyMonthlyBudgetCents", store: UserDefaults.standard)
    private var monthlyBudgetCents: Int = 0
    @AppStorage("dailyExcludedCategories", store: UserDefaults.standard)
    private var excludedCategories = "ai,住房,水电煤,话费网费,社保,Rent,Utilities"
    @State private var now = Date()
    @State private var showSettings = false
    @State private var showCalculation = false
    @EnvironmentObject private var hubClient: HubIncomeClient

    let topEdge: CGFloat
    let bottomEdge: CGFloat
    let onAdd: () -> Void
    let onShowLog: () -> Void
    let onShowInsights: () -> Void

    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return value
    }

    private var snapshot: Result<DailyAllowanceResult, Error> {
        Result {
            let metadata = qianjiMetadata.first
            let primaryBookID = metadata?.value(forKey: "primaryBookID") as? String
            let sourceNamespace = metadata?.value(forKey: "sourceNamespace") as? String
            let transactionsByID = Dictionary(transactions.compactMap { transaction in
                transaction.id.map { ($0, transaction) }
            }, uniquingKeysWith: { first, _ in first })
            func event(for transaction: Transaction) throws -> DailyAllowanceEvent {
                guard let date = transaction.date, transaction.amount.isFinite, transaction.amount >= 0,
                      let cents = Int64(exactly: (transaction.amount * 100).rounded()) else {
                    throw AllowanceDisplayError.invalidTransaction
                }
                return DailyAllowanceEvent(date: date, category: transaction.category?.name ?? "未分类", amountCents: cents, kind: transaction.income ? .income : .expense)
            }
            var events = try transactions.filter { transaction in
                guard transaction.value(forKey: "qianjiSourceKey") == nil else { return false }
                guard let primaryBookID else { return true }
                guard let category = transaction.category,
                      let origin = QianjiCategoryCatalog.shared.record(for: category) else { return true }
                return origin.bookId == primaryBookID
            }.map { try event(for: $0) }
            for source in qianjiSourceRecords {
                guard source.value(forKey: "sourceNamespace") as? String == sourceNamespace,
                      source.value(forKey: "bookID") as? String == primaryBookID,
                      source.value(forKey: "currencyCode") as? String == "CNY",
                      (source.value(forKey: "budgetExcluded") as? NSNumber)?.boolValue != true else { continue }
                if let projectionID = source.value(forKey: "projectionID") as? UUID {
                    // Local edits and deletions of an imported ordinary bill affect its budget.
                    if let transaction = transactionsByID[projectionID] { events.append(try event(for: transaction)) }
                } else {
                    let amount = (source.value(forKey: "budgetExpenseCents") as? NSNumber)?.int64Value ?? 0
                    guard amount > 0, let date = source.value(forKey: "occurredAt") as? Date else { continue }
                    events.append(DailyAllowanceEvent(date: date, category: source.value(forKey: "categoryName") as? String ?? "未分类", amountCents: amount, kind: .expense))
                }
            }
            return try DailyAllowanceCalculator.calculate(
                monthlyBudgetCents: Int64(monthlyBudgetCents),
                events: events,
                now: now,
                calendar: calendar,
                excludedCategories: Set(excludedCategories.split(separator: ",").map(String.init))
            )
        }
    }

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

                switch snapshot {
                case .success(let result):
                    allowanceCard(result)
                    detailsCard(result)
                case .failure:
                    VStack(alignment: .leading, spacing: 10) {
                        Label("暂时无法计算额度", systemImage: "exclamationmark.circle")
                            .font(.headline)
                        Text("账单存在缺失日期或无效金额。请先检查账单，预算不会把它们当成零。")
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
                HubIncomeSummaryView(client: hubClient)

                Text("按北京时间和本月账单计算。固定账单、工作成本单独预留；应用报表收益不会自动变成可花余额。")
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
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { now = $0 }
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
            Text("按本月剩余预算分配")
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

    private func detailsCard(_ result: DailyAllowanceResult) -> some View {
        let spent = result.eligibleExpensesBeforeTodayCents + result.eligibleExpensesTodayCents
        let remaining = Int64(monthlyBudgetCents) - spent
        return VStack(spacing: 15) {
            detailRow("本月日常预算", Self.money(Int64(monthlyBudgetCents)))
            detailRow("本月日常已花", Self.money(spent))
            Divider()
            detailRow(remaining < 0 ? "本月已超支" : "本月日常剩余", Self.money(remaining.magnitude))
            Text("还剩 \(result.daysRemainingIncludingToday) 天，没花完的额度会分配到后面的日子。")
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
        guard case .success(let result) = snapshot else { return "请先检查账单中的日期和金额。" }
        return """
        本月日常预算：\(Self.money(monthlyBudgetCents))
        今天之前已花：\(Self.money(result.eligibleExpensesBeforeTodayCents))
        本月剩余天数：\(result.daysRemainingIncludingToday)天（含今天）

        余下预算平均分给剩余天数，得到今天起始额度 \(Self.money(result.todayStartingCents))；再扣掉今天已花的 \(Self.money(result.eligibleExpensesTodayCents))。

        明天额度按目前账单预估，今天继续记账后会更新。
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
}

private enum AllowanceDisplayError: Error { case invalidTransaction }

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
        WidgetCenter.shared.reloadTimelines(ofKind: "PersonalDailyAllowance")
        dismiss()
    }
}
