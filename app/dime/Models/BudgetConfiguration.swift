import Foundation

/// Personal fork: the budget rules the home page calculates with, in one place.
/// The calculators hold no amounts or dates of their own; change them here.
/// A `nil` start day applies the newest rule to every budget day.
enum BudgetConfiguration {
    /// First budget day the home page recalculates from, in Beijing time.
    /// nil starts from the day this install first calculates a budget, so a new
    /// install never inherits the history of the device it was built on.
    static let historyStartBudgetDay: String? = nil

    /// Days the newer rules take effect on.
    /// Deposit from net income instead of net income plus customer refunds.
    static let netIncomeDepositStartDay: String? = nil
    /// A negative net income is split between deposit and living money as well.
    static let negativeNetIncomeSplitStartDay: String? = nil
    /// Fixed costs are reserved daily instead of from a monthly target.
    static let fixedDailyReserveStartDay: String? = nil

    /// Amount set aside for fixed costs on every day from `fixedDailyReserveStartDay`.
    static let fixedDailyReserveCents: Int64 = 0

    /// Monthly fixed-cost target for the days before `fixedDailyReserveStartDay`,
    /// until the user edits it.
    static let defaultFixedFundingTargetCents: Int64 = 0

    /// Monthly allowance the daily allowance widget falls back to when none was saved.
    static let defaultMonthlyBudgetCents: Int64 = 0
}
