import Combine
import CoreData
import SwiftUI

/// Personal fork: an allowance is a spending plan, not the balance of a bank account.
@MainActor
struct DailyAllowanceView: View {
    @ObservedObject private var budgetStore = DailyBudgetStore.shared
    @ObservedObject private var incomeSavings = IncomeSavingsLedger.shared
    @EnvironmentObject private var hubClient: HubIncomeClient
    @Environment(\.managedObjectContext) private var context
    @ObservedObject private var qianjiMigration = QianjiMigration.shared
    @State private var now = Date()
    @State private var showSettings = false
    @State private var showCalculation = false
    @State private var showFixedFundingSettings = false
    @State private var showIncome = false

    let topEdge: CGFloat
    let bottomEdge: CGFloat
    let onShowLog: () -> Void
    let onShowInsights: () -> Void

    private var incomeDataDay: String {
        let date = DailyBudgetStore.calendar.date(byAdding: .day, value: -2, to: now)!
        return DailySavingsCalculator.dayKey(date, calendar: DailyBudgetStore.calendar)
    }

    private var incomeText: String {
        hubClient.daySnapshot(for: incomeDataDay).totalCents.map { BudgetHomeStyle.amount($0) } ?? "待更新"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                BudgetHomeHeader(date: now) { showSettings = true }
                BudgetIncomeRow(amountText: incomeText) { showIncome = true }

                BudgetTodayCard(
                    remainingCents: budgetStore.todayRemainingCents,
                    spentCents: budgetStore.todaySpentCents,
                    onShowCalculation: { showCalculation = true }
                )
                BudgetFundsCards(
                    savedCents: budgetStore.totalSavedCents,
                    savedTodayCents: budgetStore.todayReserveCents,
                    depositCents: budgetStore.totalDepositCents,
                    depositTodayCents: budgetStore.todayDepositCents,
                    fixedFundedCents: budgetStore.fixedFundedCents,
                    fixedTargetCents: budgetStore.fixedTargetCents,
                    hasIncomeError: budgetStore.error != nil,
                    onEditFixed: { showFixedFundingSettings = true }
                )
                BudgetHomeShortcuts(onShowLog: onShowLog, onShowInsights: onShowInsights)

                if let message = budgetStore.error {
                    Text(message).font(.footnote).foregroundColor(.red)
                }
                if let message = qianjiMigration.error {
                    Text("钱迹导入未完成：\(message)").font(.footnote).foregroundColor(.red)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, topEdge + 12)
            .padding(.bottom, bottomEdge + 100)
        }
        .background { BudgetHomeBackdrop(topEdge: topEdge) }
        .sheet(isPresented: $showSettings) { DailyAllowanceSettingsView() }
        .sheet(isPresented: $showFixedFundingSettings) {
            FixedFundingSettingsView(ledger: incomeSavings)
        }
        .sheet(isPresented: $showIncome) {
            IncomeBreakdownView(day: incomeDataDay).environmentObject(hubClient)
        }
        .alert("今日额度怎么算", isPresented: $showCalculation) {
            Button("明白了", role: .cancel) {}
        } message: {
            Text("昨晚更新的收益扣除同收益日 AI 成本后，50%存款，10%预留为省下来的，再预留下月固定开销，余下是今天的生活费。收入不够当天固定预留时，全部用于生活。今天没花完的生活费，零点后计入累计。")
        }
        .onAppear { budgetStore.start(context: context) }
        .task(id: incomeDataDay) {
            await hubClient.refresh(day: incomeDataDay)
            budgetStore.refresh()
        }
        .refreshable {
            await hubClient.refresh()
            await hubClient.refresh(day: incomeDataDay)
            budgetStore.refresh()
        }
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) {
            now = $0
            budgetStore.refresh(now: $0)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            now = Date()
        }
    }
}

private struct BudgetHomeBackdrop: View {
    let topEdge: CGFloat

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                LinearGradient(
                    colors: [Color(red: 0.88, green: 0.94, blue: 1.0), Color(red: 0.97, green: 0.97, blue: 1.0)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                Image("HomeLandscape")
                    .resizable()
                    .scaledToFit()
                    .frame(width: geometry.size.width)
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .white, location: 0.22),
                            .init(color: .white, location: 0.94),
                            .init(color: .clear, location: 1)
                        ], startPoint: .top, endPoint: .bottom)
                    }
                    .offset(y: topEdge + 28)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

@MainActor
struct DailyAllowanceInlineBalance: View {
    @ObservedObject private var store = DailyBudgetStore.shared
    @Environment(\.managedObjectContext) private var context

    var body: some View {
        Text(store.todayRemainingCents.map { "今天还能花 \(BudgetHomeStyle.amount($0))" } ?? "今天额度待更新")
            .foregroundColor((store.todayRemainingCents ?? 0) < 0 ? .red : .secondary)
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .accessibilityIdentifier("entryTodayRemainingAmount")
            .onAppear { store.start(context: context) }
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
    @AppStorage("dailyExcludedCategories", store: UserDefaults.standard)
    private var excludedCategories = "ai,住房,水电煤,话费网费,社保,Rent,Utilities"
    @State private var categories = ""

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("生活费计算方式")) {
                    Text("每日生活费按已确认的收入自动分配，收入变化时额度也会调整。")
                }
                Section(header: Text("不计入生活费的支出分类")) {
                    Text("这些分类的支出不会减少今日可用生活费。")
                    TextField("分类名称，用逗号分隔", text: $categories)
                }
            }
            .navigationTitle("生活费设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: save) }
            }
            .onAppear { categories = excludedCategories }
        }
    }

    private func save() {
        excludedCategories = categories.replacingOccurrences(of: "，", with: ",")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: ",")
        DailyBudgetStore.shared.refresh()
        dismiss()
    }
}
