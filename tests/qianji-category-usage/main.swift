import Foundation

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fatalError("FAIL: \(message)") }
}

func category(
    _ id: String,
    book: String = "book-a",
    parent: String? = nil,
    order: Int
) -> QianjiCategoryRecord {
    QianjiCategoryRecord(
        id: id,
        bookId: book,
        name: id,
        parentId: parent,
        type: 0,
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
