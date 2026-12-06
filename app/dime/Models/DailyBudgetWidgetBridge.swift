import Foundation
import WidgetKit

/// Hands today's living figures to the home-screen widget through the shared
/// App Group container; the widget process cannot read this app's ledger itself.
enum DailyBudgetWidgetBridge {
    static let appGroupIdentifier = "group.com.example.personalbudget"
    static let widgetKind = "DailyBudgetJarsWidget"

    private struct Payload: Codable, Equatable {
        let day: String
        let incomeCents: Int64
        let spentCents: Int64
        let remainingCents: Int64
    }

    private static let snapshotKey = "dailyBudgetWidgetSnapshot"
    private static let lastReloadKey = "dailyBudgetWidgetLastReload"
    /// WidgetKit budgets timeline reloads, so an unchanged day is reloaded at most this often.
    private static let repeatReloadInterval: TimeInterval = 30 * 60

    static var sharedDefaults: UserDefaults? { UserDefaults(suiteName: appGroupIdentifier) }

    /// Publishes today's figures. `nil` values mean the budget could not be computed
    /// and are not published, so the widget keeps the last good snapshot for that day.
    @MainActor
    static func publish(now: Date = Date(), incomeCents: Int64?, spentCents: Int64?, remainingCents: Int64?) {
        guard let defaults = sharedDefaults, let income = incomeCents,
              let spent = spentCents, let remaining = remainingCents else { return }
        let payload = Payload(
            day: DailySavingsCalculator.dayKey(now, calendar: DailyBudgetStore.calendar),
            incomeCents: income, spentCents: spent, remainingCents: remaining
        )
        guard let data = try? JSONEncoder().encode(payload) else { return }
        let previous = defaults.data(forKey: snapshotKey)
        defaults.set(data, forKey: snapshotKey)
        let lastReload = defaults.object(forKey: lastReloadKey) as? Date
        let isUnchanged = previous == data
        let reloadedRecently = lastReload.map { now.timeIntervalSince($0) < repeatReloadInterval } ?? false
        guard !isUnchanged || !reloadedRecently else { return }
        defaults.set(now, forKey: lastReloadKey)
        WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
    }
}
