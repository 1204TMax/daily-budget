import SwiftUI

struct BudgetHomeHeader: View {
    let date: Date
    let onSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("每天向前一点")
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .italic()
                .foregroundStyle(BudgetHomeStyle.headerInk)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            HStack(alignment: .center, spacing: 10) {
                Text(date, formatter: Self.dateFormatter)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.SubtitleText)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Button(action: onSettings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(BudgetHomeStyle.headerInk)
                        .frame(width: 44, height: 44)
                        .background(.white.opacity(0.78), in: Circle())
                        .overlay {
                            Circle()
                                .strokeBorder(.white.opacity(0.9), lineWidth: 1)
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("设置每日预算")
            }
            .frame(height: 44)
        }
        .padding(.top, 2)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .top) {
            GeometryReader { geometry in
                Image("HomeLandscape")
                    .resizable()
                    .aspectRatio(2172.0 / 724.0, contentMode: .fit)
                    .frame(width: geometry.size.width)
                    .frame(width: geometry.size.width, height: 136, alignment: .bottom)
                    .overlay {
                        LinearGradient(
                            colors: [.white.opacity(0.12), .white.opacity(0.38)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                    .clipped()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .frame(height: 136)
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "M月d日 EEEE"
        return formatter
    }()
}
