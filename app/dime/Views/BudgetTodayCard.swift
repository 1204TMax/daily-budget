import SwiftUI

struct BudgetTodayCard: View {
    let remainingCents: Int64
    let spentCents: Int64
    let onShowCalculation: () -> Void

    private var remainingTitle: String {
        remainingCents < 0 ? "今天已超支" : "今天还能花"
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text(remainingTitle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("今天已花")
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.system(size: 17, weight: .medium))

            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(BudgetHomeStyle.amount(remainingCents.magnitude))
                    .font(.system(size: 42, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("todayRemainingAmount")

                Text("/")
                    .font(.system(size: 22, weight: .regular, design: .rounded))
                    .foregroundStyle(.white.opacity(0.58))
                    .padding(.horizontal, 8)

                Text(BudgetHomeStyle.amount(spentCents))
                    .font(.system(size: 20, weight: .medium, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .foregroundStyle(.white.opacity(0.82))
            }
            .monospacedDigit()
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            remainingCents < 0 ? BudgetHomeStyle.overdrawn : BudgetHomeStyle.navy,
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .onTapGesture(perform: onShowCalculation)
    }
}
