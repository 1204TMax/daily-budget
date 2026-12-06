import Foundation

/// A read-only summary of the editable ledger. Imported transactions already carry
/// their refund-adjusted amounts. Budget allocations and source snapshots are separate.
struct ExpenseAnalysis {
    enum Period: Hashable {
        case month
        case year

        var component: Calendar.Component { self == .month ? .month : .year }
        var bucketComponent: Calendar.Component { self == .month ? .day : .month }
    }

    struct Entry {
        let date: Date
        let amountCents: Int64
        let income: Bool
        let category: String?
        let note: String?

        init(date: Date, amountCents: Int64, income: Bool, category: String?, note: String? = nil) {
            self.date = date
            self.amountCents = amountCents
            self.income = income
            self.category = category
            self.note = note
        }

        fileprivate var categoryName: String {
            let trimmed = category?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? "未分类" : trimmed
        }
    }

    struct Bucket: Identifiable {
        let index: Int
        var expenseCents: Int64 = 0
        var incomeCents: Int64 = 0
        var id: Int { index }
    }

    struct CategoryTotal: Identifiable {
        let name: String
        let amountCents: Int64
        let share: Double
        let changeCents: Int64
        let expenses: [Entry]
        var id: String { name }
    }

    enum CalculationError: LocalizedError {
        case missingDate, invalidAmount, amountOverflow

        var errorDescription: String? {
            switch self {
            case .missingDate: return "有一笔账单缺少记账日期。"
            case .invalidAmount: return "有一笔账单的金额无效。"
            case .amountOverflow: return "账单合计超出了可统计的金额范围。"
            }
        }
    }

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }()

    let expenseCents: Int64
    let incomeCents: Int64
    var balanceCents: Int64 { incomeCents - expenseCents }
    let dailyAverageCents: Int64
    let buckets: [Bucket]
    let expenseCategories: [CategoryTotal]

    /// Fetch both periods with `date >= start AND date < end` so a midnight
    /// transaction belongs only to the new period.
    static func range(period: Period, anchor: Date) -> DateInterval {
        let current = calendar.dateInterval(of: period.component, for: anchor)!
        let start = calendar.date(byAdding: period.component, value: -1, to: current.start)!
        return DateInterval(start: start, end: current.end)
    }

    init(period: Period, anchor: Date, entries: [Entry], now: Date = Date()) throws {
        let calendar = Self.calendar
        let current = calendar.dateInterval(of: period.component, for: anchor)!
        let comparison = Self.range(period: period, anchor: anchor)
        let indices = calendar.range(of: period.bucketComponent, in: period.component, for: anchor)!
        var buckets = indices.map { Bucket(index: $0) }
        var income: Int64 = 0
        var expense: Int64 = 0
        var currentExpenses: [String: [Entry]] = [:]
        var previousExpenses: [String: Int64] = [:]

        for entry in entries where entry.date >= comparison.start && entry.date < current.end && entry.date <= now {
            guard entry.amountCents >= 0 else { throw CalculationError.invalidAmount }
            guard entry.amountCents > 0 else { continue }
            if entry.date < current.start {
                guard !entry.income else { continue }
                let name = entry.categoryName
                previousExpenses[name] = try Self.sum(previousExpenses[name, default: 0], entry.amountCents)
            } else {
                let offset = calendar.component(period.bucketComponent, from: entry.date) - indices.lowerBound
                if entry.income {
                    income = try Self.sum(income, entry.amountCents)
                    buckets[offset].incomeCents += entry.amountCents
                } else {
                    expense = try Self.sum(expense, entry.amountCents)
                    buckets[offset].expenseCents += entry.amountCents
                    currentExpenses[entry.categoryName, default: []].append(entry)
                }
            }
        }

        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        let lastBoundary = min(current.end, tomorrow)
        let days = Int64(max(1, calendar.dateComponents([.day], from: current.start, to: lastBoundary).day!))
        dailyAverageCents = expense / days + ((expense % days) * 2 >= days ? 1 : 0)
        expenseCents = expense
        incomeCents = income
        self.buckets = buckets
        expenseCategories = Self.rank(currentExpenses, previous: previousExpenses, total: expense)
    }

    private static func sum(_ lhs: Int64, _ rhs: Int64) throws -> Int64 {
        let (amount, overflow) = lhs.addingReportingOverflow(rhs)
        guard !overflow else { throw CalculationError.amountOverflow }
        return amount
    }

    private static func rank(_ current: [String: [Entry]], previous: [String: Int64], total: Int64) -> [CategoryTotal] {
        current.map { name, expenses in
            let amount = expenses.reduce(0) { $0 + $1.amountCents }
            return CategoryTotal(
                name: name,
                amountCents: amount,
                share: Double(amount) / Double(total),
                changeCents: amount - previous[name, default: 0],
                expenses: expenses.sorted { $0.date > $1.date }
            )
        }.sorted {
            $0.amountCents == $1.amountCents ? $0.name < $1.name : $0.amountCents > $1.amountCents
        }
    }
}

#if os(iOS)
extension ExpenseAnalysis.Entry {
    init(transaction: Transaction) throws {
        guard let date = transaction.date else { throw ExpenseAnalysis.CalculationError.missingDate }
        guard transaction.amount >= 0, let cents = Int64(exactly: (transaction.amount * 100).rounded()) else {
            throw ExpenseAnalysis.CalculationError.invalidAmount
        }
        self.init(
            date: date, amountCents: cents, income: transaction.income,
            category: transaction.category?.name, note: transaction.note
        )
    }
}
#endif
