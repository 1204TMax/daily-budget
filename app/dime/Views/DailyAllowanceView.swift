import Combine
import SwiftUI

/// Personal fork: an allowance is a spending plan, not the balance of a bank account.
@MainActor
struct DailyAllowanceView: View {
    @ObservedObject private var budgetStore = DailyBudgetStore.shared
    @EnvironmentObject private var hubClient: HubIncomeClient
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var qianjiMigration = QianjiMigration.shared
    @State private var now = Date()
    @State private var lastEveningIncomeCheck: Date?
    @State private var showSettings = false
    @State private var showCalculation = false
    @State private var showIncome = false

    let topEdge: CGFloat
    let bottomEdge: CGFloat
    let onShowLog: () -> Void
    @Binding var showsExpenseAnalysis: Bool

    private var yesterday: String { dayKey(daysAgo: 1) }
    private var budgetSourceDay: String { dayKey(daysAgo: 2) }

    private var displayedIncome: HubIncomeDaySnapshot {
        hubClient.daySnapshot(for: budgetSourceDay)
    }

    private func dayKey(daysAgo: Int) -> String {
        let calendar = DailyBudgetStore.calendar
        let date = calendar.date(byAdding: .day, value: -daysAgo, to: now)!
        return DailySavingsCalculator.dayKey(date, calendar: calendar)
    }

    private var incomeText: String {
        guard let productIncome = displayedIncome.totalCents else { return "金额不可用" }
        let (total, overflow) = productIncome.addingReportingOverflow(
            budgetStore.recordedIncomeCents(forSourceDay: displayedIncome.day)
        )
        return overflow ? "金额不可用" : BudgetHomeStyle.amount(total)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                BudgetHomeHeader(date: now, showsExpenseAnalysis: $showsExpenseAnalysis, onSettings: { showSettings = true })
                BudgetIncomeRow(amountText: incomeText) { showIncome = true }

                BudgetTodayCard(
                    remainingCents: budgetStore.todayRemainingCents,
                    spentCents: budgetStore.todaySpentCents,
                    onShowCalculation: { showCalculation = true }
                )
                BudgetFundsCards(
                    savedCents: budgetStore.totalSavedCents,
                    savedTodayCents: budgetStore.todaySavedCents,
                    depositCents: budgetStore.totalDepositCents,
                    depositTodayCents: budgetStore.todayDepositCents,
                    fixedReserveCents: budgetStore.currentMonthFixedReserveCents,
                    fixedBalanceCents: budgetStore.currentMonthFixedBalanceCents,
                    fixedTargetCents: budgetStore.fixedTargetCents,
                    hasIncomeError: budgetStore.error != nil
                )
                BudgetHomeShortcuts(onShowLog: onShowLog)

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
        .sheet(isPresented: $showIncome) {
            IncomeBreakdownView(
                day: displayedIncome.day,
                usedForToday: displayedIncome.day == budgetSourceDay
            ).environmentObject(hubClient)
        }
        .sheet(isPresented: $showCalculation) {
            BudgetCalculationSheet(sourceDay: budgetSourceDay)
        }
        .task(id: budgetSourceDay) { await hubClient.refresh(day: budgetSourceDay) }
        .refreshable {
            await hubClient.refresh()
            if !hubClient.daySnapshot(for: yesterday).isComplete {
                await hubClient.refresh(day: yesterday)
            }
            budgetStore.refresh()
        }
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) {
            now = $0
            budgetStore.refresh(now: $0)
            checkEveningIncome(at: $0)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            now = Date()
        }
    }

    private func checkEveningIncome(at time: Date) {
        let day = yesterday
        guard scenePhase == .active,
              hubClient.isAuthenticated,
              DailyBudgetStore.calendar.component(.hour, from: time) >= 20,
              !hubClient.daySnapshot(for: day).isComplete,
              lastEveningIncomeCheck.map({ time.timeIntervalSince($0) >= 5 * 60 }) ?? true else { return }
        lastEveningIncomeCheck = time
        Task { await hubClient.refresh(day: day) }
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

    var body: some View {
        Text(store.todayRemainingCents.map { "今天还能花 \(BudgetHomeStyle.amount($0))" } ?? "今天额度待更新")
            .foregroundColor((store.todayRemainingCents ?? 0) < 0 ? .red : .secondary)
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .accessibilityIdentifier("entryTodayRemainingAmount")
    }
}

/// Personal fork: the living card opens a concrete arithmetic breakdown plus a
/// per-day ledger, replacing the old paragraph-style explanation alert.
@MainActor
private struct BudgetCalculationSheet: View {
    @ObservedObject private var budgetStore = DailyBudgetStore.shared
    @EnvironmentObject private var hubClient: HubIncomeClient
    @Environment(\.dismiss) private var dismiss
    let sourceDay: String

    private var snapshot: HubIncomeDaySnapshot { hubClient.daySnapshot(for: sourceDay) }

    /// The old rule skimmed 10% from every day whose income exceeded the fixed share.
    private var reclaimTotalCents: Int64? {
        guard let days = budgetStore.incomeResult?.days else { return nil }
        var total: Int64 = 0
        for day in days where day.livingBudgetCents != nil {
            let allocatable = max(0, day.grossIncomeCents)
            if allocatable > day.dailyFixedTargetCents { total += allocatable / 10 }
        }
        return total
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if let today = budgetStore.incomeResult?.today {
                        todaySection(today)
                        dailySection
                    } else {
                        Text(budgetStore.error ?? "预算暂时无法计算，原记录已保留。")
                            .font(.footnote)
                            .foregroundColor(.red)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("今天怎么算")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func todaySection(_ today: IncomeDailyBudgetDayResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("今天的算式")
            row("今日收入", today.grossIncomeCents)
            ForEach(HubIncomeApp.allCases) { app in
                productSubRow(app)
            }
            subRow("账本收入", text: BudgetHomeStyle.amount(budgetStore.recordedIncomeCents(forSourceDay: sourceDay)))
            row(today.usesNetIncomeForDeposit ? "存款（净收入的一半）" : "存款（一半）", today.depositCents)
            row("固定开销", today.fixedReserveCents)
            if today.refundCents > 0 || (today.splitsNegativeNetIncome && today.grossIncomeCents < 0) {
                Text(refundExplanation(for: today))
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            row("今日生活费", today.livingBudgetCents, emphasis: true, tint: tint(for: today.livingBudgetCents))
            row("已花", today.eligibleExpenseCents)
            row("现在剩余", today.todayRemainingCents, emphasis: true, tint: tint(for: today.todayRemainingCents))
            if !snapshot.isComplete {
                Text("有产品缺报，先按 0 计算，补上后自动重算。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
    }

    private var dailySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("每日分账")
            if let days = budgetStore.incomeResult?.days {
                let pendingDays = days.filter { $0.incomeStatus == .pending }.count
                if pendingDays > 0 {
                    Text("有\(pendingDays)天的工作台收益未齐，补齐后会自动重算。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .accessibilityIdentifier("budgetHistoryPendingDays")
                }
                dailyHeaderRow
                ForEach(days.reversed(), id: \.budgetDay) { day in
                    dailyRow(day)
                }
                Divider()
                HStack(alignment: .firstTextBaseline) {
                    Text("累计省下")
                        .font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Text(budgetStore.totalSavedCents.map { BudgetHomeStyle.amount($0, minimumFractionDigits: 2) } ?? "待更新")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(tint(for: budgetStore.totalSavedCents))
                }
                if let transfer = budgetStore.reconciliation?.monthCloseTransferCents, transfer > 0 {
                    Text("已结束月份的固定开销不够付，月末已从存款补足，累计 \(BudgetHomeStyle.amount(transfer, minimumFractionDigits: 2))。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                if let reclaim = reclaimTotalCents {
                    Text("结余 = 生活费 − 当天花销；其中收回的原 10% 备用金合计 \(BudgetHomeStyle.amount(reclaim))。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    private func productSubRow(_ app: HubIncomeApp) -> some View {
        let report = snapshot.reports[app]
        let text = report?.state == .reported
            ? report?.amountWithoutCurrencySymbolText ?? "—"
            : report?.state.title ?? "待更新"
        return subRow(app.title, text: text)
    }

    private var dailyHeaderRow: some View {
        HStack(spacing: 0) {
            Text("日期")
                .frame(width: 46, alignment: .leading)
            ForEach(["收入", "存款", "固定", "结余"], id: \.self) { title in
                Text(title)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundColor(.secondary)
    }

    private func dailyRow(_ day: IncomeDailyBudgetDayResult) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 0) {
                Text(String(day.budgetDay.suffix(5)))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondary)
                    .frame(width: 46, alignment: .leading)
                    .accessibilityIdentifier("budgetHistoryDay-\(day.budgetDay)")
                dailyCell(day.grossIncomeCents)
                dailyCell(day.depositCents)
                dailyCell(day.fixedReserveCents)
                dailyCell(day.todayRemainingCents, tint: tint(for: day.todayRemainingCents))
            }
            if day.refundCents > 0 {
                Text("App Store 顾客退款 \(BudgetHomeStyle.amount(day.refundCents))")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.vertical, 1)
    }

    @ViewBuilder
    private func dailyCell(_ cents: Int64?, tint: Color = .primary) -> some View {
        Text(cents.map { BudgetHomeStyle.jarAmount($0) } ?? "待更新")
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .monospacedDigit()
            .foregroundColor(tint)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func row(_ title: String, _ cents: Int64?, emphasis: Bool = false, tint: Color = .primary) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: emphasis ? 17 : 15, weight: emphasis ? .semibold : .regular))
            Spacer()
            Text(cents.map { BudgetHomeStyle.amount($0, minimumFractionDigits: 2) } ?? "待更新")
                .font(.system(size: emphasis ? 21 : 16, weight: emphasis ? .bold : .medium, design: .rounded))
                .monospacedDigit()
                .foregroundColor(tint)
        }
    }

    private func refundExplanation(for day: IncomeDailyBudgetDayResult) -> String {
        if day.splitsNegativeNetIncome {
            return "App Store 退款对开发者所得的影响，由存款和生活费结余各承担一半。"
        }
        let customerRefund = BudgetHomeStyle.amount(day.refundCents)
        return day.usesNetIncomeForDeposit
            ? "今日收入已反映退款对开发者所得的影响。顾客退款金额为 \(customerRefund)。"
            : "App Store 顾客退款 \(customerRefund)，按当时的预算规则计入分账。"
    }

    private func subRow(_ title: String, text: String) -> some View {
        HStack {
            Text(title)
                .font(.footnote)
                .foregroundColor(.secondary)
                .padding(.leading, 12)
            Spacer()
            Text(text)
                .font(.footnote)
                .monospacedDigit()
                .foregroundColor(.secondary)
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(.secondary)
    }

    private func tint(for cents: Int64?) -> Color {
        (cents ?? 0) < 0 ? BudgetHomeStyle.overdrawn : .primary
    }
}

@MainActor
struct DailyAllowanceSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("dailyExcludedCategories", store: UserDefaults.standard)
    private var excludedCategories = DailyBudgetStore.defaultExcludedCategories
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
