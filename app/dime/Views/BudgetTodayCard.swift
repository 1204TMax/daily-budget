import SwiftUI

struct BudgetTodayCard: View {
    let remainingCents: Int64?
    let spentCents: Int64
    let onShowCalculation: () -> Void

    private var isOverdrawn: Bool {
        guard let remainingCents else { return false }
        return remainingCents < 0
    }

    private var remainingText: String {
        guard let remainingCents else { return "待更新" }
        return BudgetHomeStyle.jarAmount(remainingCents)
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 25, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [BudgetHomeStyle.livingTop, BudgetHomeStyle.livingBottom],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                Circle()
                    .fill(BudgetHomeStyle.livingGlow.opacity(0.58))
                    .frame(width: geometry.size.width * 0.62)
                    .blur(radius: 32)
                    .offset(x: geometry.size.width * 0.40, y: geometry.size.height * 0.22)

                BudgetLivingHill()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.78, green: 0.94, blue: 0.63),
                                Color(red: 0.66, green: 0.88, blue: 0.50)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .accessibilityHidden(true)

                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Image("HomeLivingScene")
                        .resizable()
                        .scaledToFit()
                        .frame(
                            width: geometry.size.width * 0.49,
                            height: geometry.size.height * 0.91
                        )
                        .scaleEffect(1.45)
                        .padding(.trailing, 7)
                        .offset(x: 27)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 15) {
                    HStack(spacing: 8) {
                        Image(systemName: "house.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(BudgetHomeStyle.livingAccent)
                            .accessibilityHidden(true)
                        Text("生活")
                            .font(.system(size: 25, weight: .bold, design: .rounded))
                            .foregroundStyle(BudgetHomeStyle.ink)
                    }

                    GeometryReader { metricsGeometry in
                        let columnSpace = max(0, metricsGeometry.size.width - 21)
                        let spentWidth = columnSpace * 0.35
                        let remainingWidth = columnSpace - spentWidth

                        HStack(alignment: .center, spacing: 10) {
                            amountColumn(title: "已花", amount: BudgetHomeStyle.jarAmount(spentCents))
                                .frame(width: spentWidth, alignment: .leading)

                            Rectangle()
                                .fill(BudgetHomeStyle.divider.opacity(0.8))
                                .frame(width: 1, height: 40)

                            amountColumn(
                                title: isOverdrawn ? "已超支" : "剩余",
                                amount: remainingText,
                                amountColor: isOverdrawn ? BudgetHomeStyle.overdrawn : BudgetHomeStyle.ink
                            )
                            .frame(width: remainingWidth, alignment: .leading)
                        }
                    }
                    .frame(height: 66)
                }
                .padding(.leading, 18)
                .padding(.vertical, 16)
                .frame(width: geometry.size.width * 0.60, alignment: .leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

                RoundedRectangle(cornerRadius: 25, style: .continuous)
                    .strokeBorder(.white.opacity(0.88), lineWidth: 1.5)
            }
            .clipShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
            .shadow(color: BudgetHomeStyle.softShadow, radius: 12, x: 0, y: 6)
            .contentShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
            .onTapGesture(perform: onShowCalculation)
        }
        .frame(height: 174)
    }

    private func amountColumn(title: String, amount: String, amountColor: Color = BudgetHomeStyle.ink) -> some View {
        VStack(alignment: .center, spacing: 4) {
            Text(title)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(BudgetHomeStyle.mutedInk)
                .lineLimit(1)

            Text(amount)
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(amountColor)
                .lineLimit(1)
                .minimumScaleFactor(0.62)
                .accessibilityIdentifier(title == "已花" ? "todaySpentAmount" : "todayRemainingAmount")
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }
}

private struct BudgetLivingHill: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.height * 0.94))
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.height * 0.69),
            control1: CGPoint(x: rect.width * 0.28, y: rect.height * 0.98),
            control2: CGPoint(x: rect.width * 0.67, y: rect.height * 0.74)
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
