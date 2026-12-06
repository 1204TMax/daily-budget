import SwiftUI

struct BudgetHomeHeader: View {
    let date: Date
    @Binding var showsExpenseAnalysis: Bool
    let onSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .center, spacing: 6) {
                Text("每天向前一点")
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                    .italic()
                    .foregroundStyle(BudgetHomeStyle.headerInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .allowsTightening(true)
                    .overlay(alignment: .bottomTrailing) {
                        Capsule()
                            .fill(Color(red: 0.41, green: 0.77, blue: 0.46))
                            .frame(width: 46, height: 3)
                            .rotationEffect(.degrees(-5))
                            .offset(x: -6, y: 5)
                    }
                    .accessibilityAddTraits(.isHeader)
                Image(systemName: "sparkles")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color(red: 1, green: 0.75, blue: 0.04))
                    .rotationEffect(.degrees(14))
                    .accessibilityHidden(true)

                Spacer(minLength: 4)

                NavigationLink(isActive: $showsExpenseAnalysis) {
                    ExpenseAnalysisView()
                } label: {
                    headerIcon("chart.bar")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("费用分析")
                .accessibilityIdentifier("homeExpenseAnalysis")

                Button(action: onSettings) { headerIcon("gearshape") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("设置每日预算")
            }
            .frame(height: 44)

            HStack(alignment: .center, spacing: 10) {
                Text(date, formatter: Self.dateFormatter)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color(red: 0.43, green: 0.46, blue: 0.45))
                    .lineLimit(1)
                Spacer(minLength: 8)
            }
            .padding(.top, 6)
            Spacer(minLength: 0)
        }
        .padding(.top, 2)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 126, alignment: .top)
    }

    private func headerIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 22, weight: .medium))
            .foregroundStyle(BudgetHomeStyle.headerInk)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "M月d日 EEEE"
        return formatter
    }()
}
