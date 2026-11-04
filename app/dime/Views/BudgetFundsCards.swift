import SwiftUI

struct BudgetFundsCards: View {
    let savedCents: Int64?
    let savedTodayCents: Int64?
    let depositCents: Int64?
    let depositTodayCents: Int64?
    let fixedFundedCents: Int64?
    let fixedTargetCents: Int64?
    let hasIncomeError: Bool
    let onEditFixed: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            fundCard(
                title: "存款",
                systemImage: "banknote.fill",
                imageName: "HomeDepositJar",
                accent: BudgetHomeStyle.depositAccent,
                top: BudgetHomeStyle.depositTop,
                bottom: BudgetHomeStyle.depositBottom
            ) {
                pairedMetrics(
                    firstLabel: "今日",
                    firstValue: depositTodayText,
                    secondLabel: "累计",
                    secondValue: depositTotalText,
                    secondIdentifier: "incomeSavingsAmount"
                )
            }

            fundCard(
                title: "固定开销",
                systemImage: nil,
                imageName: "HomeFixedJar",
                accent: BudgetHomeStyle.fixedAccent,
                top: BudgetHomeStyle.fixedTop,
                bottom: BudgetHomeStyle.fixedBottom,
                showsEditButton: true,
                onEdit: onEditFixed
            ) {
                pairedMetrics(
                    firstLabel: "已备",
                    firstValue: fixedFundedText,
                    secondLabel: "目标",
                    secondValue: fixedTargetText
                )
                .accessibilityIdentifier("fixedBudgetFundingAmounts")
                .accessibilityLabel(
                    "已预留\(fixedFundedText)，目标\(fixedTargetText)"
                )

                ProgressView(value: fixedProgress)
                    .tint(BudgetHomeStyle.fixedAccent)
                    .frame(height: 4)
                    .accessibilityLabel(fixedProgressAccessibilityLabel)
            }

            fundCard(
                title: "今日省下",
                systemImage: "leaf.fill",
                imageName: "HomeSavedJar",
                accent: BudgetHomeStyle.dailySavedAccent,
                top: BudgetHomeStyle.dailySavedTop,
                bottom: BudgetHomeStyle.dailySavedBottom
            ) {
                pairedMetrics(
                    firstLabel: "今日",
                    firstValue: savedTodayCents.map { BudgetHomeStyle.amount($0) } ?? "待更新",
                    secondLabel: "累计",
                    secondValue: savedCents.map { BudgetHomeStyle.amount($0) } ?? "待更新",
                    secondIdentifier: "cumulativeSavedAmount"
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var depositTodayText: String {
        guard !hasIncomeError, let depositTodayCents else { return "待更新" }
        return BudgetHomeStyle.amount(depositTodayCents)
    }

    private var depositTotalText: String {
        guard !hasIncomeError, let depositCents else { return "待更新" }
        return BudgetHomeStyle.amount(depositCents)
    }

    private var fixedFundedText: String {
        guard !hasIncomeError, let fixedFundedCents else { return "待更新" }
        return BudgetHomeStyle.amount(fixedFundedCents)
    }

    private var fixedProgress: Double {
        guard !hasIncomeError, let fixedFundedCents, let fixedTargetCents, fixedTargetCents > 0 else { return 0 }
        return min(1, max(0, Double(fixedFundedCents) / Double(fixedTargetCents)))
    }

    private var fixedTargetText: String {
        fixedTargetCents.map { BudgetHomeStyle.amount($0) } ?? "待更新"
    }

    private var fixedProgressAccessibilityLabel: String {
        fixedFundedText == "待更新" || fixedTargetText == "待更新"
            ? "固定支出筹款进度，待更新"
            : "固定支出筹款进度"
    }

    private func fundCard<Content: View>(
        title: String,
        systemImage: String?,
        imageName: String,
        accent: Color,
        top: Color,
        bottom: Color,
        showsEditButton: Bool = false,
        onEdit: @escaping () -> Void = {},
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 3) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(accent)
                }

                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(BudgetHomeStyle.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, showsEditButton ? 44 : 0)
            .frame(height: 40)
            .overlay(alignment: .trailing) {
                if showsEditButton {
                    Button(action: onEdit) {
                        Image(systemName: "pencil")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(accent)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("编辑固定支出金额")
                }
            }

            Image(imageName)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .frame(height: 112)
                .scaleEffect(1.45)
                .clipped()
                .accessibilityHidden(true)

            Spacer(minLength: 2)

            VStack(spacing: 2) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .frame(height: 240)
        .background(
            LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 21, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 21, style: .continuous)
                .strokeBorder(.white.opacity(0.92), lineWidth: 1.4)
        }
        .shadow(color: BudgetHomeStyle.softShadow.opacity(0.72), radius: 8, x: 0, y: 4)
    }

    private func pairedMetrics(
        firstLabel: String,
        firstValue: String,
        firstIdentifier: String? = nil,
        secondLabel: String,
        secondValue: String,
        secondIdentifier: String? = nil
    ) -> some View {
        Group {
            if firstValue.count > 5 || secondValue.count > 5 {
                VStack(spacing: 2) {
                    metricRow(firstLabel, value: firstValue, identifier: firstIdentifier)
                    metricRow(secondLabel, value: secondValue, identifier: secondIdentifier)
                }
            } else {
                VStack(spacing: 3) {
                    HStack(spacing: 2) {
                        metricLabel(firstLabel)
                            .frame(maxWidth: .infinity)
                        metricLabel(secondLabel)
                            .frame(maxWidth: .infinity)
                    }
                    .frame(height: 16)

                    HStack(spacing: 4) {
                        metricValue(firstValue, identifier: firstIdentifier)
                            .frame(maxWidth: .infinity)

                        Rectangle()
                            .fill(BudgetHomeStyle.divider.opacity(0.58))
                            .frame(width: 1, height: 21)

                        metricValue(secondValue, identifier: secondIdentifier)
                            .frame(maxWidth: .infinity)
                    }
                    .frame(height: 26)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func metricRow(_ title: String, value: String, identifier: String?) -> some View {
        HStack(spacing: 4) {
            metricLabel(title)
            Spacer(minLength: 0)
            metricValue(value, identifier: identifier)
                .minimumScaleFactor(0.72)
        }
        .frame(height: 26)
    }

    private func metricLabel(_ value: String) -> some View {
        Text(value)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(BudgetHomeStyle.mutedInk)
            .lineLimit(1)
    }

    private func metricValue(_ value: String, identifier: String?) -> some View {
        Group {
            if let identifier {
                Text(value)
                    .accessibilityIdentifier(identifier)
            } else {
                Text(value)
            }
        }
        .font(.system(size: 17, weight: .semibold, design: .rounded))
        .monospacedDigit()
        .foregroundStyle(BudgetHomeStyle.ink)
        .lineLimit(1)
        .minimumScaleFactor(0.88)
    }
}
