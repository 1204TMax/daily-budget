import Foundation
import SwiftUI

enum BudgetHomeStyle {
    static let ink = Color.PrimaryText
    static let navy = Color(red: 0.15, green: 0.25, blue: 0.36)
    static let overdrawn = Color(red: 0.60, green: 0.27, blue: 0.24)
    static let savedBackground = Color(red: 0.88, green: 0.94, blue: 0.87)
    static let savedInk = Color(red: 0.16, green: 0.30, blue: 0.21)
    static let accountBackground = Color.SecondaryBackground

    static func amount<T: BinaryInteger>(_ cents: T, minimumFractionDigits: Int = 2) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = minimumFractionDigits
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSDecimalNumber(string: String(cents)).dividing(by: 100)) ?? "—"
    }
}
