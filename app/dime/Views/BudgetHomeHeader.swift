import SwiftUI

struct BudgetHomeHeader: View {
    let date: Date
    let onSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                Text(date, formatter: Self.dateFormatter)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.SubtitleText)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Button(action: onSettings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Color.PrimaryText)
                        .frame(width: 44, height: 44)
                        .background(
                            Color(red: 0.91, green: 0.96, blue: 0.92),
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .contentShape(Circle())
                .accessibilityLabel("设置每日预算")
            }

            Text("每天向前一点")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(Color.PrimaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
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
