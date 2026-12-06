import SwiftUI
import WidgetKit

private struct Snapshot: Decodable {
    let day: String
    let incomeCents: Int64
    let spentCents: Int64
    let remainingCents: Int64
}

private enum Shared {
    static let appGroupIdentifier = "group.com.example.personalbudget"
    static let snapshotKey = "dailyBudgetWidgetSnapshot"

    static var defaults: UserDefaults? { UserDefaults(suiteName: appGroupIdentifier) }

    static func loadSnapshot() -> Snapshot? {
        guard let data = defaults?.data(forKey: snapshotKey) else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    /// Beijing calendar day, matching the app's budget day.
    static func dayKey(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func nextMidnight(after date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date))!
        return tomorrow.addingTimeInterval(60)
    }
}

private struct Entry: TimelineEntry {
    let date: Date
    let snapshot: Snapshot?
}

private struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry {
        Entry(date: Date(), snapshot: Snapshot(
            day: Shared.dayKey(Date()), incomeCents: 131_512, spentCents: 7_430, remainingCents: 38_326
        ))
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: Date(), snapshot: Shared.loadSnapshot()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        // Figures only change when the app recomputes, so one entry serves until tomorrow.
        completion(Timeline(entries: [Entry(date: Date(), snapshot: Shared.loadSnapshot())],
                            policy: .after(Shared.nextMidnight(after: Date()))))
    }
}

private struct Jar {
    let title: String
    let imageName: String
    let top: Color
    let bottom: Color

    static let income = Jar(title: "今日收入", imageName: "WidgetIncomeJar",
                            top: Color(red: 0.91, green: 0.99, blue: 0.94), bottom: Color(red: 0.81, green: 0.96, blue: 0.86))
    static let spent = Jar(title: "今日已花", imageName: "WidgetSpentJar",
                           top: Color(red: 1.00, green: 0.97, blue: 0.87), bottom: Color(red: 1.00, green: 0.91, blue: 0.65))
    static let remaining = Jar(title: "今日还剩", imageName: "WidgetRemainingJar",
                               top: Color(red: 0.97, green: 0.94, blue: 1.00), bottom: Color(red: 0.89, green: 0.82, blue: 0.99))
}

private func jarAmount(_ cents: Int64?) -> String {
    guard let cents else { return "待更新" }
    return (cents / 100).formatted(.number.locale(Locale(identifier: "zh_CN")))
}

private struct JarCard: View {
    let jar: Jar
    let cents: Int64?

    private var ink: Color { Color(red: 0.02, green: 0.10, blue: 0.05) }

    var body: some View {
        // The jar sits entirely above the caption; nothing is drawn over the glass.
        VStack(spacing: 0) {
            Image(jar.imageName)
                .resizable()
                .scaledToFit()
                .frame(height: 76)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            Text(jar.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Color(red: 0.15, green: 0.20, blue: 0.17))
                .padding(.bottom, 1)
            Text(jarAmount(cents))
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .padding(.bottom, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            LinearGradient(colors: [jar.top, jar.bottom], startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.white.opacity(0.92), lineWidth: 1.4)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(jar.title) \(jarAmount(cents))")
    }
}

private struct JarsView: View {
    let entry: Entry

    /// Yesterday's figures are not today's, so a new day shows a waiting state until the app recomputes.
    private var isCurrent: Bool { entry.snapshot?.day == Shared.dayKey(entry.date) }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            JarCard(jar: .income, cents: isCurrent ? entry.snapshot?.incomeCents : nil)
            JarCard(jar: .spent, cents: isCurrent ? entry.snapshot?.spentCents : nil)
            JarCard(jar: .remaining, cents: isCurrent ? entry.snapshot?.remainingCents : nil)
        }
        .padding(8)
        .widgetBackground {
            LinearGradient(colors: [Color(red: 0.92, green: 0.96, blue: 1.00), Color(red: 0.88, green: 0.93, blue: 1.00)],
                           startPoint: .top, endPoint: .bottom)
        }
    }
}

private extension View {
    @ViewBuilder
    func widgetBackground<Background: View>(@ViewBuilder _ background: () -> Background) -> some View {
        if #available(iOSApplicationExtension 17.0, *) {
            containerBackground(for: .widget) { background() }
        } else {
            self.background(background())
        }
    }
}

struct DailyBudgetJarsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DailyBudgetJarsWidget", provider: Provider()) { entry in
            JarsView(entry: entry)
        }
        .configurationDisplayName("今日预算")
        .description("今日收入、今日已花和今日还剩")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabledIfAvailable()
    }
}

private extension WidgetConfiguration {
    func contentMarginsDisabledIfAvailable() -> some WidgetConfiguration {
        if #available(iOSApplicationExtension 17.0, *) {
            return contentMarginsDisabled()
        }
        return self
    }
}

@main
struct DailyBudgetJarsWidgetBundle: WidgetBundle {
    var body: some Widget {
        DailyBudgetJarsWidget()
    }
}
