import SwiftUI
import UIKit

struct CategoryBadge: View {
    let name: String
    var isSelected = false
    var tint: Color = .red
    var size: CGFloat = 40

    private var resolvedSymbolName: String? {
        guard let symbol = symbolName(for: name), UIImage(systemName: symbol) != nil else { return nil }
        return symbol
    }

    private var glyphSize: CGFloat {
        size * 0.475
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(isSelected ? tint : Color(uiColor: .secondarySystemBackground))

            if let symbol = resolvedSymbolName {
                Image(systemName: symbol)
                    .font(.system(size: glyphSize, weight: .medium))
                    .foregroundColor(isSelected ? .white : Color(uiColor: .tertiaryLabel))
            } else {
                Text(String(name.prefix(1)))
                    .font(.system(size: glyphSize, weight: .semibold, design: .rounded))
                    .foregroundColor(isSelected ? .white : Color(uiColor: .tertiaryLabel))
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(name)
    }

    private func symbolName(for name: String) -> String? {
        if name.contains("餐") || name.contains("食") { return "fork.knife" }
        if name.contains("衣") || name.contains("服") { return "tshirt" }
        if name.contains("交通") || name.contains("公交") { return "bus" }
        if name.contains("旅") { return "airplane" }
        if name.contains("话费") || name.contains("网费") || name.contains("通信") { return "phone.fill" }
        if name.contains("学") || name.contains("课") { return "book.closed.fill" }
        if name.contains("日用") || name.contains("纸") { return "toiletpaper.fill" }
        if name.contains("住房") || name.contains("房") { return "house.fill" }
        if name.contains("美妆") || name.contains("理发") { return "scissors" }
        if name.contains("医疗") || name.contains("医") { return "cross.case.fill" }
        if name.contains("红包") || name.contains("礼") { return "gift.fill" }
        if name.contains("娱乐") { return "gamecontroller.fill" }
        if name.contains("数码") || name.contains("电器") || name.contains("相机") { return "camera.fill" }
        if name.contains("运动") { return "figure.run" }
        if name.contains("其它") || name.contains("其他") { return "square.grid.2x2.fill" }
        if name.contains("水电") || name.contains("电煤") || name.contains("能源") { return "bolt.fill" }
        if name.contains("存款") || name.contains("工资") || name.contains("收入") { return "banknote.fill" }
        if name.contains("家居") || name.contains("家具") { return "house.fill" }
        if name.contains("饮料") || name.contains("咖啡") { return "cup.and.saucer.fill" }
        if name.contains("父母") || name.contains("家人") { return "person.fill" }
        if name.contains("水果") { return "leaf.fill" }
        if name.contains("工作") { return "briefcase.fill" }
        if name.contains("股票") || name.contains("基金") { return "chart.line.uptrend.xyaxis" }
        if name.contains("二手") { return "arrow.left.arrow.right" }
        if name.contains("还钱") || name.contains("还款") { return "arrow.uturn.backward" }
        if name.contains("外快") || name.contains("兼职") { return "clock.fill" }
        return nil
    }
}
