import Foundation
import SwiftUI

enum BudgetHomeStyle {
    static let ink = Color(red: 0.02, green: 0.10, blue: 0.05)
    static let mutedInk = Color(red: 0.15, green: 0.20, blue: 0.17)
    static let headerInk = Color(red: 0.02, green: 0.12, blue: 0.07)
    static let overdrawn = Color(red: 0.72, green: 0.25, blue: 0.22)
    static let divider = Color(red: 0.42, green: 0.48, blue: 0.42)

    static let livingTop = Color(red: 1.00, green: 0.98, blue: 0.91)
    static let livingBottom = Color(red: 1.00, green: 0.94, blue: 0.79)
    static let livingGlow = Color(red: 0.75, green: 0.92, blue: 0.60)
    static let livingAccent = Color(red: 0.96, green: 0.62, blue: 0.06)

    static let savedInk = ink
    static let depositAccent = Color(red: 0.18, green: 0.65, blue: 0.34)
    static let depositTop = Color(red: 0.91, green: 0.99, blue: 0.94)
    static let depositBottom = Color(red: 0.81, green: 0.96, blue: 0.86)
    static let fixedAccent = Color(red: 0.55, green: 0.35, blue: 0.91)
    static let fixedTop = Color(red: 0.97, green: 0.94, blue: 1.00)
    static let fixedBottom = Color(red: 0.89, green: 0.82, blue: 0.99)
    static let dailySavedAccent = Color(red: 0.93, green: 0.57, blue: 0.04)
    static let dailySavedTop = Color(red: 1.00, green: 0.97, blue: 0.87)
    static let dailySavedBottom = Color(red: 1.00, green: 0.91, blue: 0.65)
    static let softShadow = Color(red: 0.32, green: 0.42, blue: 0.33).opacity(0.12)

    static let incomeRowTop = Color(red: 0.91, green: 0.99, blue: 0.94)
    static let incomeRowBottom = Color(red: 0.81, green: 0.96, blue: 0.87)
    static let shortcutGreen = Color(red: 0.12, green: 0.66, blue: 0.34)
    static let shortcutPurple = Color(red: 0.50, green: 0.30, blue: 0.87)
    static let primaryActionGreen = Color(red: 0.04, green: 0.75, blue: 0.25)

    static func jarAmount(_ cents: Int64) -> String {
        (cents / 100).formatted(.number.locale(Locale(identifier: "zh_CN")))
    }

    static func amount<T: BinaryInteger>(_ cents: T, minimumFractionDigits: Int = 0) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        formatter.minimumFractionDigits = minimumFractionDigits
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSDecimalNumber(string: String(cents)).dividing(by: 100)) ?? "—"
    }
}
