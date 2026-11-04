import SwiftUI

struct BudgetIncomeRow: View {
    let amountText: String
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 10) {
                Image(systemName: "creditcard")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(BudgetHomeStyle.depositAccent)
                    .frame(width: 30, height: 30)

                Text("昨日收入")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BudgetHomeStyle.ink)
                    .lineLimit(1)

                Text(amountText)
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(BudgetHomeStyle.savedInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .layoutPriority(1)

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BudgetHomeStyle.depositAccent.opacity(0.78))
                    .frame(width: 14, height: 20)
            }
            .padding(.horizontal, 13)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(
                LinearGradient(
                    colors: [BudgetHomeStyle.incomeRowTop, BudgetHomeStyle.incomeRowBottom],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(.white.opacity(0.9), lineWidth: 1.2)
            }
            .shadow(color: BudgetHomeStyle.softShadow.opacity(0.65), radius: 7, x: 0, y: 3)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("yesterdayIncomeRow")
    }
}
