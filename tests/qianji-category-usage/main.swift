import Foundation

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fatalError("FAIL: \(message)") }
}

func category(
    _ id: String,
    book: String = "book-a",
    name: String? = nil,
    parent: String? = nil,
    type: Int = 0,
    order: Int
) -> QianjiCategoryRecord {
    QianjiCategoryRecord(
        id: id,
        bookId: book,
        name: name ?? id,
        parentId: parent,
        type: type,
        sourceOrder: order
    )
}

let categories = [
    category("food", order: 9),
    category("meal-a", parent: "food", order: 2),
    category("meal-b", parent: "food", order: 1),
    category("other-food", book: "book-b", order: 1),
    category("unused", order: 0)
]
let food = QianjiCategoryIdentity(bookID: "book-a", categoryID: "food")
let mealA = QianjiCategoryIdentity(bookID: "book-a", categoryID: "meal-a")
let mealB = QianjiCategoryIdentity(bookID: "book-a", categoryID: "meal-b")
let otherBookFood = QianjiCategoryIdentity(bookID: "book-b", categoryID: "other-food")
let directCounts = [mealA: 3, mealB: 2, otherBookFood: 1]
let totals = QianjiCategoryUsageOrdering.aggregate(categories: categories, directCounts: directCounts)
check(totals[food] == 5, "parent frequency includes all descendants")
check(totals[mealA] == 3, "direct frequency preserved")
check(totals[otherBookFood] == 1, "same IDs remain scoped to their book")

let ordered = QianjiCategoryUsageOrdering.ordered(categories, usageCounts: totals, onlyUsed: true)
check(ordered.map(\.id) == ["food", "meal-a", "meal-b", "other-food"], "popular first, stable source order for ties, unused removed")

let fallbacks = [
    category("used-expense", name: "餐饮", type: 0, order: 5),
    category("unused-expense", name: "网购", type: 0, order: 0),
    category("unused-fixed-expense", name: "车贷", type: 0, order: 6),
    category("unused-same-name-income", name: "车贷", type: 1, order: 7),
    category("expense-other", name: "其它", type: 0, order: 99),
    category("used-income", name: "工资", type: 1, order: 3),
    category("income-other", name: "其他", type: 1, order: 9)
]
let fallbackCounts = [
    QianjiCategoryIdentity(bookID: "book-a", categoryID: "used-expense"): 4,
    QianjiCategoryIdentity(bookID: "book-a", categoryID: "used-income"): 1
]
let fallbackOrdering = QianjiCategoryUsageOrdering.ordered(fallbacks, usageCounts: fallbackCounts, onlyUsed: true)
check(
    fallbackOrdering.map(\.id) == ["used-expense", "used-income", "unused-fixed-expense", "income-other", "expense-other"],
    "unused fixed expenses and catchalls stay available while other unused categories remain hidden"
)

let longNumericID = "17040979022167892"
check(
    QianjiCategoryHistoryUsage.categoryID(from: "{\"cateid\":17040979022167892}") == longNumericID,
    "large JSON integer category ID keeps exact digits"
)
check(
    QianjiCategoryHistoryUsage.categoryID(from: "{\"cateid\":\"17040979022167892\"}") == longNumericID,
    "string category ID keeps exact digits"
)
check(QianjiCategoryHistoryUsage.categoryID(from: "{\"cateid\":null}") == nil, "null category stays unused")

print("PASS: Qianji category usage aggregation, sorting, and exact ID parsing")
