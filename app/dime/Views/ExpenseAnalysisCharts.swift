import SwiftUI

struct ExpenseTrendCard: View {
    let analysis: ExpenseAnalysis
    let period: ExpenseAnalysis.Period

    private enum Filter: String, CaseIterable {
        case expense = "支出"
        case income = "收入"
        case both = "全部"
    }

    @State private var filter = Filter.expense
    @State private var selectedIndex: Int?

    private let expenseColor = Color(hex: "D65F48")
    private let incomeColor = Color(hex: "27856B")

    private var unit: String { period == .month ? "日" : "月" }

    private var peak: Int64 {
        analysis.buckets.reduce(0) { maximum, bucket in
            max(maximum, filter == .income ? 0 : bucket.expenseCents, filter == .expense ? 0 : bucket.incomeCents)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(period == .month ? "日收支统计" : "月收支统计")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if filter == .both {
                    HStack(spacing: 10) {
                        legend("支出", color: expenseColor)
                        legend("收入", color: incomeColor)
                    }
                    .accessibilityHidden(true)
                }
            }

            if peak > 0 {
                barChart(peak: peak)
                if let selectedIndex, let bucket = analysis.buckets.first(where: { $0.index == selectedIndex }) {
                    Text("\(bucket.index)\(unit)  ·  \(amounts(for: bucket))")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.secondary)
                }
            } else {
                Text(filter == .both ? "本期没有收支记录" : "本期没有\(filter.rawValue)记录")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 100)
            }

            Picker("图表收支类型", selection: $filter) {
                ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onChange(of: period) { _ in selectedIndex = nil }
    }

    private func legend(_ label: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).font(.caption).foregroundColor(.secondary)
        }
    }

    private func barChart(peak: Int64) -> some View {
        // Round the scale in cents so even a single-cent entry has distinct axis labels.
        let magnitude = pow(10, floor(log10(Double(peak))))
        let ceiling = max(2, ceil(Double(peak) / magnitude) * magnitude)
        let plotHeight: CGFloat = 128
        let labelIndices = period == .month ? [1, 8, 15, 22, analysis.buckets.count] : [1, 3, 6, 9, 12]

        return HStack(alignment: .top, spacing: 7) {
            VStack(alignment: .trailing) {
                Text(axisAmount(ceiling))
                Spacer()
                Text(axisAmount(ceiling / 2))
                Spacer()
                Text("0")
            }
            .font(.caption2.monospacedDigit())
            .foregroundColor(.secondary)
            .frame(height: plotHeight + 12)
            .offset(y: -6)
            .accessibilityHidden(true)

            GeometryReader { geometry in
                let width = geometry.size.width
                let column = width / CGFloat(analysis.buckets.count)
                ZStack(alignment: .topLeading) {
                    Path { path in
                        for y in [CGFloat.zero, plotHeight / 2, plotHeight] {
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: width, y: y))
                        }
                    }
                    .stroke(Color.secondary.opacity(0.22), style: StrokeStyle(lineWidth: 0.7, dash: [3, 4]))
                    .accessibilityHidden(true)

                    HStack(alignment: .bottom, spacing: 0) {
                        ForEach(analysis.buckets) { bucket in
                            Button {
                                selectedIndex = selectedIndex == bucket.index ? nil : bucket.index
                            } label: {
                                HStack(alignment: .bottom, spacing: filter == .both ? 1 : 0) {
                                    if filter != .income {
                                        bar(bucket.expenseCents, color: expenseColor, ceiling: ceiling, height: plotHeight)
                                    }
                                    if filter != .expense {
                                        bar(bucket.incomeCents, color: incomeColor, ceiling: ceiling, height: plotHeight)
                                    }
                                }
                                .frame(width: min(18, column * 0.80))
                                .frame(width: column, height: plotHeight, alignment: .bottom)
                                .background(selectedIndex == bucket.index ? Color.secondary.opacity(0.12) : .clear)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(bucket.index)\(unit)，\(amounts(for: bucket))")
                        }
                    }

                    ForEach(labelIndices, id: \.self) { index in
                        Text("\(index)\(unit)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .fixedSize()
                            .position(x: min(max((CGFloat(index) - 0.5) * column, 10), width - 12), y: plotHeight + 13)
                            .accessibilityHidden(true)
                    }
                }
            }
            .frame(height: plotHeight + 24)
        }
        .padding(.top, 3)
    }

    private func bar(_ cents: Int64, color: Color, ceiling: Double, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(color)
            .frame(height: cents > 0 ? max(1, CGFloat(Double(cents) / ceiling) * height) : 0)
    }

    private func amounts(for bucket: ExpenseAnalysis.Bucket) -> String {
        let expense = "支出 " + BudgetHomeStyle.amount(bucket.expenseCents, minimumFractionDigits: 2)
        let income = "收入 " + BudgetHomeStyle.amount(bucket.incomeCents, minimumFractionDigits: 2)
        switch filter {
        case .expense: return expense
        case .income: return income
        case .both: return expense + "，" + income
        }
    }

    private func axisAmount(_ cents: Double) -> String {
        let yuan = cents / 100
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...2))
        if yuan >= 100_000_000 { return (yuan / 100_000_000).formatted(format) + "亿" }
        if yuan >= 10_000 { return (yuan / 10_000).formatted(format) + "万" }
        return yuan.formatted(format)
    }
}

struct ExpenseCategoryCard: View {
    let analysis: ExpenseAnalysis
    let period: ExpenseAnalysis.Period
    let onSelectCategory: (ExpenseAnalysis.CategoryTotal) -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var comparison: String { period == .month ? "较上月" : "较上年" }

    private let colors = ["#E67452", "#E8A335", "#44A588", "#83B957", "#4E8ACC", "#5DAFBE", "#9679BE", "#DA86A1"]
        + Color.colorArray

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("支出分类")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            if analysis.expenseCents > 0 {
                donut
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)

                HStack {
                    Text("分类 / 占比")
                    Spacer()
                    Text("金额 / " + comparison)
                }
                .font(.caption)
                .foregroundColor(.secondary)
                .accessibilityHidden(true)

                ForEach(Array(analysis.expenseCategories.enumerated()), id: \.element.id) { index, category in
                    categoryRow(category, color: color(at: index))
                }
            } else {
                Text("本期没有支出记录")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 100)
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func color(at index: Int) -> Color {
        Color(hex: colors[index % colors.count])
    }

    private var donut: some View {
        ZStack {
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let stroke = size.width * 0.11
                let radius = (size.width - stroke) / 2
                var start = -90.0
                for (index, category) in analysis.expenseCategories.enumerated() {
                    let sweep = category.share * 360
                    let gap = analysis.expenseCategories.count == 1 ? 0 : min(1.7, sweep * 0.12)
                    var arc = Path()
                    arc.addArc(center: center, radius: radius, startAngle: .degrees(start + gap / 2),
                               endAngle: .degrees(start + sweep - gap / 2), clockwise: false)
                    context.stroke(arc, with: .color(color(at: index)), lineWidth: stroke)
                    start += sweep
                }
            }

            VStack(spacing: 4) {
                Text("支出合计")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text(BudgetHomeStyle.amount(analysis.expenseCents, minimumFractionDigits: 2))
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
            }
            .frame(width: 120)
        }
        .frame(width: 172, height: 172)
        .accessibilityElement(children: .combine)
    }

    private func categoryRow(_ category: ExpenseAnalysis.CategoryTotal, color: Color) -> some View {
        let percent = category.share < 0.0001 && category.share > 0
            ? "<0.01%" : category.share.formatted(.percent.precision(.fractionLength(0...2)))
        let change = BudgetHomeStyle.amount(category.changeCents.magnitude, minimumFractionDigits: 2)
        let changeLabel = category.changeCents == 0 ? "持平" : (category.changeCents > 0 ? "↑ " : "↓ ") + change
        let spokenChange = category.changeCents == 0 ? "持平" : (category.changeCents > 0 ? "增加" : "减少") + change + "元"
        let amount = BudgetHomeStyle.amount(category.amountCents, minimumFractionDigits: 2)

        return Button { onSelectCategory(category) } label: {
            HStack(spacing: 10) {
                CategoryBadge(name: category.name, isSelected: true, tint: color, size: 34)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(category.name).font(.subheadline.weight(.medium))
                        Spacer(minLength: 8)
                        Text(amount).font(.subheadline.weight(.semibold)).monospacedDigit()
                    }
                    HStack(alignment: .center, spacing: 8) {
                        Text(percent)
                        Spacer()
                        Text(changeLabel)
                            .foregroundColor(changeColor(category.changeCents))
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.secondary.opacity(0.12))
                            Capsule().fill(color).frame(width: geometry.size.width * CGFloat(category.share))
                        }
                    }
                    .frame(height: 4)
                }
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(category.name)，\(amount)元，占\(percent)，\(comparison)\(spokenChange)")
        .accessibilityHint("查看支出账单")
        .accessibilityIdentifier("expenseAnalysisCategory-\(category.name)")
    }

    private func changeColor(_ cents: Int64) -> Color {
        guard cents != 0 else { return .secondary }
        if colorScheme == .dark { return Color(uiColor: cents > 0 ? .systemRed : .systemGreen) }
        return Color(hex: cents > 0 ? "#AC4235" : "#17745A")
    }
}
