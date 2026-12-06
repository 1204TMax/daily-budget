import CoreData
import SwiftUI

struct ExpenseAnalysisView: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var period = ExpenseAnalysis.Period.month
    @State private var anchor = Date()
    @State private var now = Date()

    private let calendar = ExpenseAnalysis.calendar
    private var isCurrent: Bool {
        calendar.isDate(anchor, equalTo: now, toGranularity: period.component)
    }

    var body: some View {
        VStack(spacing: 0) {
            if textSize.isAccessibilitySize {
                VStack(spacing: 4) { periodPicker; periodNavigation }
                    .padding(.horizontal, 16)
            } else {
                HStack(spacing: 8) {
                    periodPicker.frame(maxWidth: 104)
                    Spacer(minLength: 0)
                    periodNavigation
                }
                .padding(.horizontal, 16)
            }

            ScrollView {
                ExpenseAnalysisReport(period: period, anchor: anchor)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
            }
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("费用分析")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarHidden(false)
        .toolbar {
            if !isCurrent {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(period == .month ? "回到本月" : "回到今年") { anchor = now }
                        .font(.subheadline)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            refreshDate()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            refreshDate()
        }
    }

    private var periodPicker: some View {
        Picker("统计周期", selection: $period) {
            Text("月").tag(ExpenseAnalysis.Period.month)
            Text("年").tag(ExpenseAnalysis.Period.year)
        }
        .pickerStyle(.segmented)
    }

    private var periodNavigation: some View {
        HStack(spacing: 0) {
            periodButton(forward: false)
            Text(period == .month ? "\(year)年\(month)月" : "\(year)年")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .fixedSize()
                .accessibilityIdentifier("expenseAnalysisPeriod")
            periodButton(forward: true)
                .disabled(isCurrent)
        }
    }

    private var year: String { String(calendar.component(.year, from: anchor)) }
    private var month: String { String(calendar.component(.month, from: anchor)) }

    private func periodButton(forward: Bool) -> some View {
        Button {
            guard let shifted = calendar.date(byAdding: period.component, value: forward ? 1 : -1, to: anchor) else { return }
            anchor = min(shifted, now)
        } label: {
            Image(systemName: forward ? "chevron.right" : "chevron.left")
                .font(.subheadline.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(period == .month ? (forward ? "下个月" : "上个月") : (forward ? "下一年" : "上一年"))
    }

    private func refreshDate() {
        let updated = Date()
        if isCurrent { anchor = updated }
        now = updated
    }
}

private struct ExpenseAnalysisReport: View {
    let period: ExpenseAnalysis.Period
    let anchor: Date
    @FetchRequest private var transactions: FetchedResults<Transaction>
    @State private var selectedCategory: ExpenseAnalysis.CategoryTotal?

    init(period: ExpenseAnalysis.Period, anchor: Date) {
        self.period = period
        self.anchor = anchor
        let range = ExpenseAnalysis.range(period: period, anchor: anchor)
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.sortDescriptors = [
            NSSortDescriptor(keyPath: \Transaction.date, ascending: false),
            NSSortDescriptor(keyPath: \Transaction.createdAt, ascending: false)
        ]
        request.predicate = NSPredicate(format: "date >= %@ AND date < %@", range.start as NSDate, range.end as NSDate)
        request.relationshipKeyPathsForPrefetching = ["category"]
        _transactions = FetchRequest(fetchRequest: request)
    }

    var body: some View {
        let report = Result {
            let entries = try transactions.map(ExpenseAnalysis.Entry.init(transaction:))
            return try ExpenseAnalysis(period: period, anchor: anchor, entries: entries)
        }
        switch report {
        case let .success(analysis):
            VStack(spacing: 12) {
                overview(analysis)
                ExpenseTrendCard(analysis: analysis, period: period)
                ExpenseCategoryCard(analysis: analysis, period: period) { selectedCategory = $0 }
            }
            .sheet(item: $selectedCategory) { category in
                if #available(iOS 16.0, *) {
                    ExpenseCategoryBillsSheet(category: category)
                        .presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
                } else {
                    ExpenseCategoryBillsSheet(category: category)
                }
            }
        case let .failure(error):
            Text("暂时无法统计：\(error.localizedDescription)")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .padding()
        }
    }

    private func overview(_ analysis: ExpenseAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("收支总览")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("元").font(.caption).foregroundColor(.secondary)
            }
            LazyVGrid(columns: [.init(.flexible(), alignment: .leading), .init(.flexible(), alignment: .leading)],
                      alignment: .leading, spacing: 14) {
                metric("支出", cents: analysis.expenseCents, color: .primary)
                metric("账本收入", cents: analysis.incomeCents, color: .primary)
                metric("结余", cents: analysis.balanceCents, color: analysis.balanceCents < 0 ? Color(uiColor: .systemRed) : .primary)
                metric("日均支出", cents: analysis.dailyAverageCents, color: .primary)
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func metric(_ label: String, cents: Int64, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.subheadline).foregroundColor(.secondary)
            Text(BudgetHomeStyle.amount(cents, minimumFractionDigits: 2))
                .font(.system(.title2, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ExpenseCategoryBillsSheet: View {
    let category: ExpenseAnalysis.CategoryTotal

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = ExpenseAnalysis.calendar
        formatter.timeZone = ExpenseAnalysis.calendar.timeZone
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(category.name)
                        .font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("expenseAnalysisBillsTitle")
                    Text("\(category.expenses.count) 笔支出")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .accessibilityIdentifier("expenseAnalysisBillCount")
                }
                Spacer(minLength: 12)
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .foregroundColor(.secondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭账单列表")
            }
            .padding(.leading, 20)
            .padding(.trailing, 12)
            .padding(.top, 24)

            List(category.expenses.indices, id: \.self) { index in
                billRow(category.expenses[index])
            }
            .listStyle(.insetGrouped)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
    }

    private func billRow(_ expense: ExpenseAnalysis.Entry) -> some View {
        let note = expense.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let details = VStack(alignment: .leading, spacing: 4) {
            Text(note.isEmpty ? category.name : note)
                .font(.body.weight(.medium))
            Text(Self.dateFormatter.string(from: expense.date))
                .font(.subheadline.monospacedDigit())
                .foregroundColor(.secondary)
        }
        let amount = Text("−" + BudgetHomeStyle.amount(expense.amountCents, minimumFractionDigits: 2))
            .font(.body.weight(.semibold).monospacedDigit())
            .foregroundColor(Color(uiColor: .systemRed))
            .layoutPriority(1)

        return Group {
            if textSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) { details; amount }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    details
                    Spacer(minLength: 0)
                    amount
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("expenseAnalysisBill")
    }
}
