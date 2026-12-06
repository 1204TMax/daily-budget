import Foundation

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fatalError("FAIL: \(message)") }
}

func checkRejected(_ label: String, _ snapshot: QianjiCategorySnapshot) throws {
    do {
        _ = try snapshot.validatedIndex()
        fatalError("FAIL: expected rejection for \(label)")
    } catch is QianjiCategoryCatalogError {
        // Expected validation failure.
    }
}

func category(
    _ id: String,
    book: String = "book-a",
    name: String? = nil,
    parent: String? = nil,
    type: Int? = 0,
    order: Int = 0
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

let valid = QianjiCategorySnapshot(
    complete: true,
    syncedAt: "synthetic",
    books: [
        QianjiBookRecord(id: "book-a", name: "工作账本"),
        QianjiBookRecord(id: "book-b", name: "日常")
    ],
    categories: [
        category("meal-b", name: "晚餐", parent: "food", order: 8),
        category("food", name: "餐饮", order: 5),
        category("meal-a", name: "早餐", parent: "food", order: 2),
        category("salary", name: "工资", type: 1, order: 1),
        category("food", book: "book-b", name: "另一账本同ID", order: 1)
    ]
)
let index = try valid.validatedIndex()

check(index.preferredBookID == "book-b", "exact 日常 book wins")
check(index.roots(bookID: "book-a", income: false).map(\.id) == ["food"], "expense roots filtered")
check(index.roots(bookID: "book-a", income: true).map(\.id) == ["salary"], "income roots filtered")
check(index.children(bookID: "book-a", parentID: "food").map(\.id) == ["meal-a", "meal-b"], "children sorted by sourceOrder")
check(index.children(bookID: "book-b", parentID: "food").isEmpty, "same category ID stays book scoped")
check(index.record(bookID: "book-a", categoryID: "food")?.icon == nil, "DTO optional icon preserved")
check(index.allCategories.map(\.bookId) == ["book-a", "book-a", "book-a", "book-a", "book-b"], "book order stable")
check(category("x", type: 0).income == false, "type 0 maps to expense")
check(category("y", type: 1).income == true, "type 1 maps to income")
check(category("z", type: nil).income == nil, "unknown type is not guessed")

let receiptCategories = [
    category("food", book: "book-a", name: "餐饮", type: 0, order: 1),
    category("mortgage", book: "book-a", name: "Rent", type: 0, order: 4),
    category("car-loan", book: "book-a", name: "车贷", parent: "food", type: 0, order: 5),
    category("expense-other", book: "book-a", name: "其它", type: 0, order: 8),
    category("salary", book: "book-a", name: "工资", type: 1, order: 2),
    category("income-housing", book: "book-a", name: "住房", type: 1, order: 3),
    category("income-other", book: "book-a", name: "其他", type: 1, order: 9),
    category("book-b-other", book: "book-b", name: "其他", type: 1, order: 1)
]
check(
    QianjiReceiptCategorySelection.select(from: receiptCategories, bookID: "book-a", categoryID: "salary", income: true)?.id == "salary",
    "a matching income category is preferred"
)
check(QianjiFixedExpense.categoryNames == ["话费网费", "住房", "车贷", "社保", "水电煤"], "fixed group contains the five requested categories in order")
check(QianjiFixedExpense.categoryName(for: " RENT ") == "住房", "old Rent category is an exact alias of 住房")
check(QianjiFixedExpense.categoryName(for: "Utilities") == "水电煤", "old Utilities category is an exact alias of 水电煤")
check(!QianjiFixedExpense.contains("住房装修"), "similarly named categories stay individual")
for fixedID in ["mortgage", "car-loan"] {
    check(
        QianjiReceiptCategorySelection.select(from: receiptCategories, bookID: "book-a", categoryID: fixedID, income: false)?.id == "expense-other",
        "a fixed expense (including a nested record or legacy alias) is routed to the expense catchall"
    )
}
check(
    QianjiReceiptCategorySelection.select(from: receiptCategories, bookID: "book-a", categoryID: "income-housing", income: true)?.id == "income-housing",
    "the same name does not change an income category"
)
check(
    QianjiReceiptCategorySelection.select(from: receiptCategories, bookID: "book-a", categoryID: "salary", income: false)?.id == "expense-other",
    "a wrong-direction category ID falls back to the expense catchall"
)
check(
    QianjiReceiptCategorySelection.select(from: receiptCategories, bookID: "book-a", categoryID: "food", income: true)?.id == "income-other",
    "a wrong-direction expense category is never selected for income"
)
check(
    QianjiReceiptCategorySelection.select(from: receiptCategories, bookID: "book-a", categoryID: nil, income: true)?.id == "income-other",
    "an unknown income category falls back to the income catchall"
)
check(
    QianjiReceiptCategorySelection.select(from: receiptCategories, bookID: "missing-book", categoryID: nil, income: true) == nil,
    "receipt fallback never crosses book boundaries"
)
check(!category("child-other", name: "其它", parent: "parent", type: 1).isCatchAll,
      "a nested category is not treated as the book catchall")

let preferredBook = QianjiCategorySnapshot(
    complete: true,
    books: [
        QianjiBookRecord(id: "ordinary", name: "日常"),
        QianjiBookRecord(id: "daily-ledger", name: "日常账本"),
        QianjiBookRecord(id: "work", name: "工作")
    ],
    categories: []
)
let preferredBookIndex = try preferredBook.validatedIndex()
check(preferredBookIndex.preferredBookID == "daily-ledger", "日常账本 takes priority over 日常")

let empty = QianjiCategorySnapshot(complete: true, books: [], categories: [])
let emptyIndex = try empty.validatedIndex()
check(emptyIndex.preferredBookID == nil, "empty complete snapshot stays unconfigured")
check(emptyIndex.allCategories.isEmpty, "empty snapshot does not synthesize categories")

let firstBookFallback = QianjiCategorySnapshot(
    complete: true,
    books: [QianjiBookRecord(id: "first", name: "家庭"), QianjiBookRecord(id: "second", name: "工作")],
    categories: []
)
let firstBookFallbackIndex = try firstBookFallback.validatedIndex()
check(firstBookFallbackIndex.preferredBookID == "first", "first book is fallback")

let roundTripped = try JSONDecoder().decode(
    QianjiCategorySnapshot.self,
    from: JSONEncoder().encode(valid)
)
let roundTrippedIndex = try roundTripped.validatedIndex()
check(roundTrippedIndex.snapshot == valid, "DTO Codable round trip")

try checkRejected("unsupported schema", QianjiCategorySnapshot(
    schemaVersion: 2, complete: true, books: [], categories: []
))
try checkRejected("incomplete response", QianjiCategorySnapshot(
    complete: false, books: [], categories: []
))
try checkRejected("duplicate book", QianjiCategorySnapshot(
    complete: true,
    books: [QianjiBookRecord(id: "dup", name: "A"), QianjiBookRecord(id: "dup", name: "B")],
    categories: []
))
try checkRejected("missing book", QianjiCategorySnapshot(
    complete: true,
    books: [QianjiBookRecord(id: "book-a", name: "A")],
    categories: [category("orphan-book", book: "missing")]
))
try checkRejected("duplicate category in same book", QianjiCategorySnapshot(
    complete: true,
    books: [QianjiBookRecord(id: "book-a", name: "A")],
    categories: [category("dup"), category("dup", order: 1)]
))
try checkRejected("unknown category type", QianjiCategorySnapshot(
    complete: true,
    books: [QianjiBookRecord(id: "book-a", name: "A")],
    categories: [category("unknown", type: 9)]
))
try checkRejected("missing category type", QianjiCategorySnapshot(
    complete: true,
    books: [QianjiBookRecord(id: "book-a", name: "A")],
    categories: [category("unknown", type: nil)]
))
try checkRejected("orphan parent", QianjiCategorySnapshot(
    complete: true,
    books: [QianjiBookRecord(id: "book-a", name: "A")],
    categories: [category("child", parent: "absent")]
))
try checkRejected("cycle", QianjiCategorySnapshot(
    complete: true,
    books: [QianjiBookRecord(id: "book-a", name: "A")],
    categories: [
        category("first", parent: "second"),
        category("second", parent: "first")
    ]
))

let tooDeepCategories = (0..<(QianjiCategorySnapshot.maximumHierarchyDepth + 1)).map { level in
    category(
        "depth-\(level)",
        parent: level == 0 ? nil : "depth-\(level - 1)",
        order: level
    )
}
try checkRejected("too-deep hierarchy", QianjiCategorySnapshot(
    complete: true,
    books: [QianjiBookRecord(id: "book-a", name: "A")],
    categories: tooDeepCategories
))

print("PASS: Qianji catalog DTO validation and tree examples")
