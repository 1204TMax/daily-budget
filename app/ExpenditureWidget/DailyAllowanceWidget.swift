import CoreData
import SwiftUI
import WidgetKit

private struct AllowanceEntry: TimelineEntry {
    let date: Date
    let remainingCents: Int64?
    let spentCents: Int64
    var carriedOverrun: Bool = false
}

private struct AllowanceProvider: TimelineProvider {
    func placeholder(in context: Context) -> AllowanceEntry {
        AllowanceEntry(date: Date(), remainingCents: 13_000, spentCents: 0)
    }

    func getSnapshot(in context: Context, completion: @escaping (AllowanceEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry(at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AllowanceEntry>) -> Void) {
        let now = Date()
        let nextRefresh = now.addingTimeInterval(15 * 60)
        completion(Timeline(entries: [entry(at: now)], policy: .after(nextRefresh)))
    }

    private func entry(at now: Date) -> AllowanceEntry {
        let defaults = UserDefaults.standard
        let budget = defaults.object(forKey: "dailyMonthlyBudgetCents") == nil
            ? BudgetConfiguration.defaultMonthlyBudgetCents : defaults.integer(forKey: "dailyMonthlyBudgetCents")
        let excluded = defaults.string(forKey: "dailyExcludedCategories")
            ?? "ai,住房,水电煤,话费网费,社保,Rent,Utilities"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let controller = DataController.shared
        guard controller.sharedStorageAvailable else {
            return AllowanceEntry(date: now, remainingCents: nil, spentCents: 0)
        }
        var result: DailyAllowanceResult?
        controller.container.viewContext.performAndWait {
            do {
                let rows = try controller.container.viewContext.fetch(Transaction.fetchRequest())
                let events = try rows.map { row -> DailyAllowanceEvent in
                    guard let date = row.date, row.amount.isFinite, row.amount >= 0,
                          let cents = Int64(exactly: (row.amount * 100).rounded()) else {
                        throw NSError(domain: "DailyAllowance", code: 1)
                    }
                    return DailyAllowanceEvent(
                        date: date, category: row.category?.name ?? "未分类",
                        amountCents: cents, kind: row.income ? .income : .expense
                    )
                }
                result = try DailyAllowanceCalculator.calculate(
                    monthlyBudgetCents: Int64(budget), events: events, now: now,
                    calendar: calendar,
                    excludedCategories: Set(excluded.split(separator: ",").map(String.init))
                )
            } catch {
                result = nil
            }
        }
        return AllowanceEntry(
            date: now, remainingCents: result?.todayRemainingCents,
            spentCents: result?.eligibleExpensesTodayCents ?? 0,
            carriedOverrun: (result?.todayStartingCents ?? 0) < 0
        )
    }
}

private struct AllowanceWidgetView: View {
    let entry: AllowanceEntry

    var body: some View {
        if #available(iOS 17.0, *) {
            content.containerBackground(for: .widget) { Color.PrimaryBackground }
        } else {
            content.background(Color.PrimaryBackground)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(entry.carriedOverrun ? "今日额度不足" : ((entry.remainingCents ?? 0) < 0 ? "今天已超支" : "今天还能花"))
                .font(.subheadline.weight(.medium))
            if let cents = entry.remainingCents {
                Text((entry.carriedOverrun ? "缺口 " : "") + money(cents.magnitude))
                    .font(.system(size: 31, weight: .semibold, design: .rounded))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                Text("已花 \(money(entry.spentCents))")
                    .font(.caption).foregroundColor(.secondary)
            } else {
                Text("打开App检查账单").font(.caption)
            }
            Spacer(minLength: 0)
            Label("记一笔", systemImage: "plus.circle.fill")
                .font(.caption.weight(.medium))
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(URL(string: "dailybudget://newExpense"))
        .background(Color.PrimaryBackground)
    }

    private func money<T: BinaryInteger>(_ cents: T) -> String {
        let number = NSDecimalNumber(string: String(cents)).dividing(by: 100)
        return "¥" + number.stringValue
    }
}

struct DailyAllowanceWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PersonalDailyAllowance", provider: AllowanceProvider()) { entry in
            AllowanceWidgetView(entry: entry)
        }
        .configurationDisplayName("今天还能花")
        .description("按日常预算和账单显示今日剩余额度。")
        .supportedFamilies([.systemSmall, .systemMedium])

    }
}
