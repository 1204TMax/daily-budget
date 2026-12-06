import SwiftUI

struct BudgetHomeShortcuts: View {
    let onShowLog: () -> Void

    var body: some View {
        Button(action: onShowLog) {
            HStack(spacing: 9) {
                Image(systemName: "doc.text.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(BudgetHomeStyle.shortcutGreen)
                    .frame(width: 32, height: 32)

                Text("查看账单")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(BudgetHomeStyle.ink)
                    .lineLimit(1)

                Spacer(minLength: 2)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(BudgetHomeStyle.shortcutGreen.opacity(0.72))
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(
                LinearGradient(colors: [BudgetHomeStyle.incomeRowTop, BudgetHomeStyle.incomeRowBottom], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(.white.opacity(0.9), lineWidth: 1.2)
            }
            .shadow(color: BudgetHomeStyle.softShadow.opacity(0.62), radius: 7, x: 0, y: 3)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("查看账单")
    }
}
