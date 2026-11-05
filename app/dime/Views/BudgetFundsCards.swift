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
                bottom: BudgetHomeStyle.depositBottom,
                front: JarMetric(label: "今日", value: depositTodayText),
                back: JarMetric(label: "累计", value: depositTotalText)
            )

            fundCard(
                title: "固定开销",
                systemImage: "calendar",
                imageName: "HomeFixedJar",
                accent: BudgetHomeStyle.fixedAccent,
                top: BudgetHomeStyle.fixedTop,
                bottom: BudgetHomeStyle.fixedBottom,
                front: JarMetric(label: "已备", value: fixedFundedText),
                back: JarMetric(label: "目标", value: fixedTargetText),
                progress: fixedProgress,
                onEdit: onEditFixed
            )

            fundCard(
                title: "今日省下",
                systemImage: "leaf.fill",
                imageName: "HomeSavedJar",
                accent: BudgetHomeStyle.dailySavedAccent,
                top: BudgetHomeStyle.dailySavedTop,
                bottom: BudgetHomeStyle.dailySavedBottom,
                front: JarMetric(label: "今日", value: savedTodayCents.map(BudgetHomeStyle.jarAmount) ?? "待更新"),
                back: JarMetric(label: "累计", value: savedCents.map(BudgetHomeStyle.jarAmount) ?? "待更新")
            )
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

    private func fundCard(
        title: String,
        systemImage: String,
        imageName: String,
        accent: Color,
        top: Color,
        bottom: Color,
        front: JarMetric,
        back: JarMetric,
        progress: Double? = nil,
        onEdit: (() -> Void)? = nil
    ) -> some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = geometry.size.height
            let art = JarArtworkGeometry(imageName: imageName)
            let bodyHeight = min(height * 0.64, width * 1.22)
            let artHeight = bodyHeight / (art.baseY - art.mouthY)
            let artWidth = artHeight * (1122.0 / 1402.0)
            let artTop = height * 0.895 - art.baseY * artHeight
            let metricCenter = height * 0.895 - bodyHeight * 0.22

            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 21, style: .continuous)
                    .fill(LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing))

                TurningJar(
                    title: title,
                    imageName: imageName,
                    front: front,
                    back: back,
                    width: width,
                    height: artHeight,
                    artworkWidth: artWidth,
                    artworkOffsetX: (0.5 - art.bodyCenterX) * artWidth,
                    metricCenterY: metricCenter - artTop
                )
                .position(x: width / 2, y: artTop + artHeight / 2)

                Text(title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(BudgetHomeStyle.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(width: width - 48, height: 40)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .leading) {
                        Image(systemName: systemImage)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(accent)
                            .frame(width: 18)
                            .accessibilityHidden(true)
                    }
                .overlay(alignment: .trailing) {
                    if let onEdit {
                        Button(action: onEdit) {
                            Image(systemName: "pencil")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(accent)
                                .frame(width: 44, height: 44, alignment: .trailing)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("编辑固定支出金额")
                    }
                }
                .padding(.horizontal, 6)
                .padding(.top, 6)

                if let progress {
                    ProgressView(value: progress)
                        .tint(accent)
                        .frame(width: width * 0.72, height: 4)
                        .position(x: width / 2, y: height * 0.94)
                        .accessibilityLabel(fixedProgressAccessibilityLabel)
                }

                RoundedRectangle(cornerRadius: 21, style: .continuous)
                    .strokeBorder(.white.opacity(0.92), lineWidth: 1.4)
                    .allowsHitTesting(false)
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
            .shadow(color: BudgetHomeStyle.softShadow.opacity(0.72), radius: 8, x: 0, y: 4)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 220)
    }
}

private struct JarMetric {
    let label: String
    let value: String
}

private struct TurningJar: View {
    let title: String
    let imageName: String
    let front: JarMetric
    let back: JarMetric
    let width: CGFloat
    let height: CGFloat
    let artworkWidth: CGFloat
    let artworkOffsetX: CGFloat
    let metricCenterY: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var angle: Double = 0
    @State private var isTurning = false

    private static let frameAngles: [Double] = [0, 35, 70, 110, 145, 180]

    private var showsBack: Bool { angle > 90 }
    private var metric: JarMetric { showsBack ? back : front }

    var body: some View {
        Button(action: turn) {
            Image(imageName)
                .resizable()
                .scaledToFit()
                .frame(width: artworkWidth, height: height)
                .offset(x: artworkOffsetX)
                .frame(width: width, height: height)
                .accessibilityHidden(true)
                .overlay {
                    VStack(spacing: 2) {
                        Text(metric.label)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(BudgetHomeStyle.mutedInk)
                        Text(metric.value)
                            .font(.system(size: min(23, width * 0.20), weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.45)
                            .foregroundStyle(BudgetHomeStyle.ink)
                            .frame(width: width * 0.65)
                    }
                    .scaleEffect(x: showsBack ? -1 : 1, y: 1)
                    .position(x: width / 2, y: metricCenterY)
                }
            .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.25)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title)，\(metric.label) \(metric.value)")
        .accessibilityHint("切换到\(showsBack ? front.label : back.label)金额")
    }

    private func turn() {
        guard !isTurning else { return }
        let startsOnBack = showsBack
        if reduceMotion {
            angle = startsOnBack ? 0 : 180
            return
        }

        isTurning = true
        Task { @MainActor in
            defer { isTurning = false }
            for frame in Self.frameAngles.dropFirst() {
                try? await Task.sleep(nanoseconds: 42_000_000)
                angle = startsOnBack ? 180 - frame : frame
            }
        }
    }
}

private struct JarArtworkGeometry {
    // The painted glass differs slightly from each image’s 1122×1402 canvas.
    let mouthY: CGFloat
    let baseY: CGFloat
    let bodyCenterX: CGFloat

    init(imageName: String) {
        switch imageName {
        case "HomeDepositJar":
            mouthY = CGFloat(144) / CGFloat(1402)
            baseY = 1230 / 1402
            bodyCenterX = 560 / 1122
        case "HomeFixedJar":
            mouthY = CGFloat(129) / CGFloat(1402)
            baseY = 1300 / 1402
            bodyCenterX = 554 / 1122
        default:
            mouthY = CGFloat(110) / CGFloat(1402)
            baseY = 1300 / 1402
            bodyCenterX = 555 / 1122
        }
    }
}
