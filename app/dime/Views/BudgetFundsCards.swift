import SwiftUI

struct BudgetFundsCards: View {
    let savedCents: Int64
    let depositCents: Int64
    let fixedFundedCents: Int64
    let fixedTargetCents: Int64
    let hasIncomeError: Bool
    let onEditFixed: () -> Void

    private let mainAmountFont = Font.system(size: 24, weight: .semibold, design: .rounded)

    var body: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("省下来的")
                    .font(.headline)
                Text(BudgetHomeStyle.amount(savedCents))
                    .font(.system(size: 36, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityIdentifier("cumulativeSavedAmount")
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(BudgetHomeStyle.savedInk)
            .background(
                BudgetHomeStyle.savedBackground,
                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
            )

            HStack(alignment: .top, spacing: 12) {
                accountCard("存款", systemImage: "lock.shield") {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(hasIncomeError ? "暂不可用" : BudgetHomeStyle.amount(depositCents))
                            .font(mainAmountFont)
                            .monospacedDigit()
                            .fixedSize(horizontal: true, vertical: false)
                            .accessibilityIdentifier("incomeSavingsAmount")
                        Spacer(minLength: 0)
                    }
                    .frame(height: 40, alignment: .leading)

                    Rectangle()
                        .fill(.clear)
                        .frame(height: 4)
                        .accessibilityHidden(true)
                }

                accountCard("固定支出", systemImage: "house", showsEditButton: true) {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(hasIncomeError ? "—" : BudgetHomeStyle.amount(fixedFundedCents))
                            .font(mainAmountFont)
                            .monospacedDigit()
                            .fixedSize(horizontal: true, vertical: false)
                        Text("/")
                            .font(.system(size: 12, weight: .regular, design: .rounded))
                            .foregroundStyle(BudgetHomeStyle.ink.opacity(0.55))
                        Text(BudgetHomeStyle.amount(fixedTargetCents, minimumFractionDigits: 0))
                            .font(.system(size: 15, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                    }
                    .frame(height: 40, alignment: .leading)
                    .accessibilityIdentifier("fixedBudgetFundingAmounts")
                    .accessibilityLabel("已预留\(BudgetHomeStyle.amount(fixedFundedCents))元，目标\(BudgetHomeStyle.amount(fixedTargetCents, minimumFractionDigits: 0))元")

                    ProgressView(value: fixedProgress)
                        .tint(BudgetHomeStyle.savedInk)
                        .frame(height: 4)
                }
            }
        }
    }

    private var fixedProgress: Double {
        hasIncomeError ? 0 : min(1, Double(fixedFundedCents) / Double(fixedTargetCents))
    }

    private func accountCard<Content: View>(
        _ title: String,
        systemImage: String,
        showsEditButton: Bool = false,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Label(title, systemImage: systemImage)
                    .font(.subheadline.weight(.medium))
                Spacer(minLength: 0)
                if showsEditButton {
                    Button(action: onEditFixed) {
                        Image(systemName: "pencil")
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("编辑固定支出金额")
                }
            }
            .frame(height: 44)

            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .frame(height: 44, alignment: .leading)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(BudgetHomeStyle.ink)
        .background(
            BudgetHomeStyle.accountBackground,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
    }
}
