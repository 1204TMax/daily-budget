import SwiftUI

struct BudgetHomeShortcuts: View {
    let onShowLog: () -> Void
    let onShowInsights: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            shortcut(
                title: "查看账单",
                systemImage: "doc.text.fill",
                accent: BudgetHomeStyle.shortcutGreen,
                top: BudgetHomeStyle.incomeRowTop,
                bottom: BudgetHomeStyle.incomeRowBottom,
                action: onShowLog
            )

            shortcut(
                title: "收支分析",
                systemImage: "chart.bar.fill",
                accent: BudgetHomeStyle.shortcutPurple,
                top: BudgetHomeStyle.fixedTop,
                bottom: BudgetHomeStyle.fixedBottom,
                action: onShowInsights
            )
        }
        .frame(maxWidth: .infinity)
    }

    private func shortcut(
        title: String,
        systemImage: String,
        accent: Color,
        top: Color,
        bottom: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: systemImage)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 28, height: 28)

                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BudgetHomeStyle.ink)
                    .lineLimit(1)

                Spacer(minLength: 2)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent.opacity(0.72))
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(
                LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing),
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
        .accessibilityLabel(title)
    }
}
