import Combine
import CoreData
import Foundation
import UIKit

@MainActor
final class DailyBudgetStore: ObservableObject {
    static let shared = DailyBudgetStore()

    @Published private(set) var result: DailySavingsResult?
    @Published private(set) var fixedSpentCents: Int64 = 0
    @Published private(set) var error: String?
    @Published private(set) var startDay: String?

    let fixedMonthlyBudgetCents: Int64 = 310_000
    private let defaults = UserDefaults.standard
    private var observers: [NSObjectProtocol] = []
    private var scheduledRefresh: DispatchWorkItem?
    private var refreshInProgress = false
    private var context: NSManagedObjectContext?

    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return value
    }
    var monthlyBudgetCents: Int64 {
        defaults.object(forKey: "dailyMonthlyBudgetCents") == nil ? 0 : Int64(defaults.integer(forKey: "dailyMonthlyBudgetCents"))
    }
    var fixedRemainingCents: Int64 { max(0, fixedMonthlyBudgetCents - fixedSpentCents) }

    private init() {}

    func start(context: NSManagedObjectContext) {
        if self.context == nil {
            self.context = context
            for name in [NSManagedObjectContext.didSaveObjectsNotification, UIApplication.willEnterForegroundNotification, UIApplication.significantTimeChangeNotification, UserDefaults.didChangeNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.scheduleRefresh() }
                })
            }
        }
        refresh(now: Date())
    }

    func refresh(now: Date = Date()) {
        guard !refreshInProgress, let context else { return }
        refreshInProgress = true
        defer { refreshInProgress = false }
        do {
            let url = try stateURL()
            let previous = FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
            var state: DailySavingsState
            if let previous {
                do { state = try JSONDecoder().decode(DailySavingsState.self, from: previous) }
                catch { throw DailySavingsError.invalidState }
            } else {
                state = DailySavingsState(startDay: DailySavingsCalculator.dayKey(now, calendar: Self.calendar), monthlyBudgetCents: monthlyBudgetCents)
            }
            let ledger = try events(context: context)
            let exclusions = Set((defaults.string(forKey: "dailyExcludedCategories") ?? "ai,住房,水电煤,话费网费,社保,Rent,Utilities").split(separator: ",").map(String.init))
            let computed = try DailySavingsCalculator.calculate(state: &state, monthlyBudgetCents: monthlyBudgetCents, events: ledger.daily, now: now, calendar: Self.calendar, excludedCategories: exclusions)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let encoded = try encoder.encode(state)
            if encoded != previous {
                try encoded.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
            }
            // Shared only with the income split ledger; this is a date, not a balance or credential.
            if defaults.string(forKey: "dailySavingsStartDay") != state.startDay {
                defaults.set(state.startDay, forKey: "dailySavingsStartDay")
            }
            let month = String(DailySavingsCalculator.dayKey(now, calendar: Self.calendar).prefix(7))
            let fixedNames: Set<String> = ["住房", "房租", "水电", "水电煤", "水费", "电费", "话费", "话费网费", "网费", "社保", "rent", "utilities"]
            var fixed: Int64 = 0
            for event in ledger.all where event.kind == .expense && event.date <= now && DailySavingsCalculator.dayKey(event.date, calendar: Self.calendar).hasPrefix(month) && fixedNames.contains(event.category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) {
                let sum = fixed.addingReportingOverflow(event.amountCents)
                guard !sum.overflow else { throw DailySavingsError.arithmeticOverflow }
                fixed = sum.partialValue
            }
            result = computed
            fixedSpentCents = fixed
            startDay = state.startDay
            error = nil
        } catch {
            result = nil
            self.error = (error as? DailySavingsError)?.localizedDescription ?? "累计预算暂时无法保存或读取，原记录已保留，请重试。"
        }
    }

    private func scheduleRefresh() {
        scheduledRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
        scheduledRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func stateURL() throws -> URL {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("DailySavingsState.json")
    }

    private func events(context: NSManagedObjectContext) throws -> (daily: [DailyAllowanceEvent], all: [DailyAllowanceEvent]) {
        let transactions = try context.fetch(NSFetchRequest<Transaction>(entityName: "Transaction"))
        let sources = try context.fetch(NSFetchRequest<NSManagedObject>(entityName: "QianjiSourceRecord"))
        let metadataRequest = NSFetchRequest<NSManagedObject>(entityName: "QianjiImportMetadata")
        metadataRequest.sortDescriptors = [NSSortDescriptor(key: "generatedAt", ascending: false)]
        metadataRequest.fetchLimit = 1
        let metadata = try context.fetch(metadataRequest).first
        let primary = metadata?.value(forKey: "primaryBookID") as? String
        let namespace = metadata?.value(forKey: "sourceNamespace") as? String
        let byID = Dictionary(transactions.compactMap { transaction in transaction.id.map { ($0, transaction) } }, uniquingKeysWith: { first, _ in first })
        func event(_ transaction: Transaction) throws -> DailyAllowanceEvent {
            guard let date = transaction.date, transaction.amount.isFinite, transaction.amount >= 0,
                  let cents = Int64(exactly: (transaction.amount * 100).rounded()) else { throw DailySavingsError.invalidAmount }
            return DailyAllowanceEvent(date: date, category: transaction.category?.name ?? "未分类", amountCents: cents, kind: transaction.income ? .income : .expense)
        }
        var daily: [DailyAllowanceEvent] = []
        var all: [DailyAllowanceEvent] = []
        for transaction in transactions where transaction.value(forKey: "qianjiSourceKey") == nil {
            if let primary, let category = transaction.category,
               let origin = QianjiCategoryCatalog.shared.record(for: category), origin.bookId != primary { continue }
            let value = try event(transaction)
            daily.append(value)
            all.append(value)
        }
        for source in sources {
            guard source.value(forKey: "sourceNamespace") as? String == namespace,
                  source.value(forKey: "bookID") as? String == primary,
                  source.value(forKey: "currencyCode") as? String == "CNY" else { continue }
            let value: DailyAllowanceEvent
            if let id = source.value(forKey: "projectionID") as? UUID {
                guard let transaction = byID[id] else { continue }
                value = try event(transaction)
            } else {
                let amount = (source.value(forKey: "budgetExpenseCents") as? NSNumber)?.int64Value ?? 0
                guard amount > 0, let date = source.value(forKey: "occurredAt") as? Date else { continue }
                value = DailyAllowanceEvent(date: date, category: source.value(forKey: "categoryName") as? String ?? "未分类", amountCents: amount, kind: .expense)
            }
            all.append(value)
            if (source.value(forKey: "budgetExcluded") as? NSNumber)?.boolValue != true { daily.append(value) }
        }
        return (daily, all)
    }
}
