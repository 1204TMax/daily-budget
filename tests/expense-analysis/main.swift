import Foundation

typealias Entry = ExpenseAnalysis.Entry

func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
    ExpenseAnalysis.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
}

let now = date(2026, 11, 19, 20)
let entries = [
    Entry(date: date(2026, 9, 30), amountCents: 89_000, income: false, category: "餐饮"),
    Entry(date: date(2026, 10, 1), amountCents: 30_000, income: false, category: "餐饮"),
    Entry(date: date(2026, 10, 31), amountCents: 30_000, income: false, category: "餐饮"),
    Entry(date: date(2026, 10, 31), amountCents: 2_000, income: true, category: "返款"),
    Entry(date: date(2026, 10, 31), amountCents: 4_000, income: true, category: "餐饮"),
    Entry(date: date(2026, 11, 1), amountCents: 100_400, income: false, category: "家居"),
    Entry(date: date(2026, 11, 1, 14), amountCents: 39_000, income: false, category: " 餐饮 ", note: "聚餐"),
    Entry(date: date(2026, 11, 19, 10), amountCents: 5_200, income: false, category: "餐饮", note: "午饭"),
    Entry(date: date(2026, 11, 19), amountCents: 28_498, income: false, category: "杂项"),
    Entry(date: now, amountCents: 1, income: false, category: nil),
    Entry(date: now, amountCents: 1, income: false, category: "  "),
    Entry(date: now, amountCents: 5_000, income: true, category: "返款"),
    Entry(date: now, amountCents: 3_000, income: true, category: "餐饮"),
    Entry(date: now, amountCents: 0, income: false, category: "餐饮"),
    Entry(date: date(2026, 11, 19, 21), amountCents: 47_000, income: false, category: "餐饮"),
    Entry(date: date(2026, 11, 20), amountCents: 41_000, income: false, category: "尚未发生"),
    Entry(date: date(2026, 12, 1), amountCents: 88_000, income: false, category: "下月")
]

let november = try ExpenseAnalysis(period: .month, anchor: now, entries: entries, now: now)
precondition(november.expenseCents == 173_100)
precondition(november.incomeCents == 8_000 && november.balanceCents == -165_100)
precondition(november.dailyAverageCents == 9_111)
precondition(november.buckets.map(\.index) == Array(1...30))
precondition(november.buckets[0].expenseCents == 139_400)
precondition(november.buckets[18].incomeCents == 8_000 && november.buckets[19].expenseCents == 0)
precondition(november.expenseCategories.map(\.name) == ["家居", "餐饮", "杂项", "未分类"])
precondition(november.expenseCategories[1].amountCents == 44_200)
precondition(november.expenseCategories[1].changeCents == -15_800)
precondition(november.expenseCategories[0].changeCents == 100_400)
precondition(abs(november.expenseCategories[0].share - 100_400.0 / 173_100.0) < 1e-10)
precondition(november.expenseCategories.last?.amountCents == 2)
precondition(november.expenseCategories.allSatisfy { $0.name != "返款" })
precondition(november.expenseCategories.reduce(0) { $0 + $1.amountCents } == november.expenseCents)
let novemberMeals = november.expenseCategories[1].expenses
precondition(novemberMeals.map(\.note) == ["午饭", "聚餐"])
precondition(novemberMeals.map(\.date) == [date(2026, 11, 19, 10), date(2026, 11, 1, 14)])
precondition(november.expenseCategories.last?.expenses.count == 2)
for category in november.expenseCategories {
    precondition(category.expenses.reduce(0) { $0 + $1.amountCents } == category.amountCents)
}

let currentYear = try ExpenseAnalysis(period: .year, anchor: now, entries: entries, now: now)
precondition(currentYear.buckets.map(\.index) == Array(1...12))
precondition(currentYear.buckets[8].expenseCents == 89_000)
precondition(currentYear.buckets[9].expenseCents == 60_000)
precondition(currentYear.buckets[10].expenseCents == november.expenseCents)
precondition(currentYear.expenseCents == 322_100 && currentYear.dailyAverageCents == 997)
let yearMeals = currentYear.expenseCategories.first { $0.name == "餐饮" }!.expenses
precondition(yearMeals.map(\.date) == [
    date(2026, 11, 19, 10), date(2026, 11, 1, 14), date(2026, 10, 31), date(2026, 10, 1), date(2026, 9, 30)
])

let lateUTC = ISO8601DateFormatter().date(from: "2024-02-29T16:00:00Z")!
let leapEntries = [
    Entry(date: date(2023, 12, 31), amountCents: 365, income: false, category: "餐饮"),
    Entry(date: date(2024, 1, 1), amountCents: 10_980, income: false, category: "餐饮"),
    Entry(date: date(2024, 2, 29), amountCents: 2_900, income: false, category: "餐饮"),
    Entry(date: lateUTC, amountCents: 4_420, income: false, category: "餐饮"),
    Entry(date: date(2025, 1, 1), amountCents: 100, income: false, category: "餐饮")
]
let leapFebruary = try ExpenseAnalysis(period: .month, anchor: date(2024, 2, 4), entries: leapEntries, now: now)
precondition(leapFebruary.buckets.count == 29 && leapFebruary.buckets.last?.expenseCents == 2_900)
precondition(leapFebruary.dailyAverageCents == 100)
let leapYear = try ExpenseAnalysis(period: .year, anchor: date(2024, 11, 30), entries: leapEntries, now: now)
precondition(leapYear.expenseCents == 18_300 && leapYear.dailyAverageCents == 50)
precondition(leapYear.buckets[2].expenseCents == 4_420)
precondition(leapYear.expenseCategories.first?.changeCents == 17_935)
let januaryRange = ExpenseAnalysis.range(period: .month, anchor: date(2025, 1, 31, 23))
precondition(januaryRange.start == date(2024, 12, 1) && januaryRange.end == date(2025, 2, 1))
let yearRange = ExpenseAnalysis.range(period: .year, anchor: date(2024, 2, 29))
precondition(yearRange.start == date(2023, 1, 1) && yearRange.end == date(2025, 1, 1))

let future = try ExpenseAnalysis(period: .month, anchor: date(2026, 12, 1), entries: entries, now: now)
precondition(future.expenseCents == 0 && future.dailyAverageCents == 0)
precondition(future.expenseCategories.isEmpty && future.incomeCents == 0)
let centAverage = try ExpenseAnalysis(period: .month, anchor: now, entries: [
    Entry(date: date(2026, 11, 1), amountCents: 1, income: false, category: "餐饮")
], now: date(2026, 11, 2))
precondition(centAverage.dailyAverageCents == 1)

let huge = Entry(date: now, amountCents: .max, income: false, category: "餐饮")
let cent = Entry(date: now, amountCents: 1, income: false, category: "其它")
do {
    _ = try ExpenseAnalysis(period: .month, anchor: now, entries: [huge, cent], now: now)
    fatalError("Overflow must surface as an error.")
} catch ExpenseAnalysis.CalculationError.amountOverflow {}
do {
    let negative = Entry(date: now, amountCents: -1, income: true, category: "其它")
    _ = try ExpenseAnalysis(period: .month, anchor: now, entries: [negative], now: now)
    fatalError("Invalid ledger amounts must surface as an error.")
} catch ExpenseAnalysis.CalculationError.invalidAmount {}

print("Expense analysis passed: monthly and annual summaries and category expenses, daily averages, calendar boundaries, signed changes, and invalid ledger amounts.")
