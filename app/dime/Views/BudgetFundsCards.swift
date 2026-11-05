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
                .accessibilityLabel("已预留\(fixedFundedText)，目标\(fixedTargetText)")
                .overlay(alignment: .bottom) {
                    ProgressView(value: fixedProgress)
                        .tint(BudgetHomeStyle.fixedAccent)
                        .frame(height: 4)
                        .offset(y: 8)
                        .accessibilityLabel(fixedProgressAccessibilityLabel)
                }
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
                    firstValue: savedTodayCents.map { BudgetHomeStyle.jarAmount($0) } ?? "待更新",
                    secondLabel: "累计",
                    secondValue: savedCents.map { BudgetHomeStyle.jarAmount($0) } ?? "待更新",
                    secondIdentifier: "cumulativeSavedAmount"
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var depositTodayText: String {
        guard !hasIncomeError, let depositTodayCents else { return "待更新" }
        return BudgetHomeStyle.jarAmount(depositTodayCents)
    }

    private var depositTotalText: String {
        guard !hasIncomeError, let depositCents else { return "待更新" }
        return BudgetHomeStyle.jarAmount(depositCents)
    }

    private var fixedFundedText: String {
        guard !hasIncomeError, let fixedFundedCents else { return "待更新" }
        return BudgetHomeStyle.jarAmount(fixedFundedCents)
    }

    private var fixedProgress: Double {
        guard !hasIncomeError, let fixedFundedCents, let fixedTargetCents, fixedTargetCents > 0 else { return 0 }
        return min(1, max(0, Double(fixedFundedCents) / Double(fixedTargetCents)))
    }

    private var fixedTargetText: String {
        fixedTargetCents.map { BudgetHomeStyle.jarAmount($0) } ?? "待更新"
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
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        GeometryReader { geometry in
            let isDepositJar = imageName == "HomeDepositJar"
            let jarWidth = geometry.size.width * (isDepositJar ? 1.50 : 1.10)
            let jarHeight = geometry.size.height * (isDepositJar ? 0.87 : 0.83)
            let metricsWidthScale: CGFloat = imageName == "HomeFixedJar" ? 0.74 : 0.72
            let metricsWidth = geometry.size.width * metricsWidthScale
            let metricsBottomPadding = geometry.size.height * 0.10

            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 21, style: .continuous)
                    .fill(LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing))

                Image(imageName)
                    .resizable()
                    .scaledToFit()
                    .frame(
                        width: jarWidth,
                        height: jarHeight,
                        alignment: .bottom
                    )
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .bottom)
                    .accessibilityHidden(true)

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
                    .padding(.trailing, showsEditButton ? 24 : 0)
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

                    Spacer(minLength: 0)

                    VStack(spacing: 3) {
                        content()
                            .frame(width: metricsWidth)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                .padding(.horizontal, 6)
                .padding(.top, 6)
                .padding(.bottom, metricsBottomPadding)

                RoundedRectangle(cornerRadius: 21, style: .continuous)
                    .strokeBorder(.white.opacity(0.92), lineWidth: 1.4)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
            .shadow(color: BudgetHomeStyle.softShadow.opacity(0.72), radius: 8, x: 0, y: 4)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 220)
    }

    private func pairedMetrics(
        firstLabel: String,
        firstValue: String,
        firstIdentifier: String? = nil,
        secondLabel: String,
        secondValue: String,
        secondIdentifier: String? = nil
    ) -> some View {
        GeometryReader { geometry in
            let columnWidth = (geometry.size.width - 5) / 2
            HStack(alignment: .top, spacing: 2) {
                metricColumn(firstLabel, value: firstValue, identifier: firstIdentifier, width: columnWidth)
                Rectangle()
                    .fill(BudgetHomeStyle.divider.opacity(0.58))
                    .frame(width: 1, height: 23)
                    .padding(.top, 19)
                metricColumn(secondLabel, value: secondValue, identifier: secondIdentifier, width: columnWidth)
            }
            .frame(width: geometry.size.width)
        }
        .frame(height: 46)
    }

    private func metricColumn(_ label: String, value: String, identifier: String?, width: CGFloat) -> some View {
        VStack(spacing: 3) {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(BudgetHomeStyle.mutedInk)
                .frame(width: width, height: 16)
            let number = Text(value)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(BudgetHomeStyle.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .allowsTightening(true)
                .frame(width: width, height: 23)
            if let identifier {
                number.accessibilityIdentifier(identifier)
            } else {
                number
            }
        }
        .frame(width: width)
    }
}
