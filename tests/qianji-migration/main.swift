import CoreData
import Foundation

@objc(Category)
public final class Category: NSManagedObject {
    @NSManaged var id: UUID?
    @NSManaged var dateCreated: Date?
    @NSManaged var income: Bool
    @NSManaged var name: String?
    @NSManaged var emoji: String?
    @NSManaged var colour: String?
    @NSManaged var order: Int64
}

private enum TestFailure: Error, CustomStringConvertible {
    case assertion(String)

    var description: String {
        switch self {
        case .assertion(let message): return message
        }
    }
}

private func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    guard condition() else { throw TestFailure.assertion(message) }
}

private func expectInvalid(_ label: String, _ operation: () throws -> Void) throws {
    do {
        try operation()
        throw TestFailure.assertion("\(label): expected validation failure")
    } catch is QianjiMigrationError {
        // Expected fail-closed validation.
    }
}

@MainActor
private func runQianjiMigrationTests() throws {
    try testValidationAndIdentity()
    try testImportIsIdempotentAndPreservesNotes()
    print("PASS: Qianji migration validation, note fidelity, projection safety, and idempotency")
}

@MainActor
private func testValidationAndIdentity() throws {
    let base = package(records: [])
    let data = try JSONEncoder().encode(base)
    let summary = try QianjiMigration.validate(data: data)
    try check(summary.sourceCount == 0, "empty complete package is valid")

    let sourceNamespace = String(repeating: "a", count: 64)
    let key = QianjiMigration.stableKey(sourceNamespace: sourceNamespace, bookID: "daily", recordID: "r1")
    try check(key.count == 64 && key.allSatisfy({ $0.isHexDigit && !$0.isUppercase }), "stable key is lowercase SHA-256 hex")
    try check(key != QianjiMigration.stableKey(sourceNamespace: sourceNamespace, bookID: "work", recordID: "r1"), "book ID scopes identity")
    try check(key != QianjiMigration.stableKey(sourceNamespace: String(repeating: "b", count: 64), bookID: "daily", recordID: "r1"), "namespace scopes identity")

    let validExpense = sourceRecord(
        id: "expense",
        bookID: "daily",
        typeCode: 0,
        amountText: "10.00",
        budgetExpenseCents: 1_000,
        categoryID: "food",
        categoryName: "餐饮",
        note: "第一行, \"quoted\"\r\n第二行 🌱",
        flag: 1,
        projection: QianjiMigrationProjection(income: false, amountText: "10.00")
    )
    let valid = package(records: [validExpense])
    let validSummary = try QianjiMigration.validate(data: JSONEncoder().encode(valid))
    try check(validSummary.sourceCount == 1, "one source bill validated")
    try check(validSummary.projectableCount == 1, "ordinary expense projects")
    try check(validSummary.budgetExpenseTotalCents == 1_000, "budget cents stay exact")

    let transferWithProjection = sourceRecord(
        id: "transfer",
        bookID: "daily",
        typeCode: 2,
        amountText: "50.00",
        budgetExpenseCents: 0,
        flag: 1,
        projection: QianjiMigrationProjection(income: false, amountText: "50.00")
    )
    try expectInvalid("transfer cannot be projected") {
        _ = try QianjiMigration.validate(data: JSONEncoder().encode(package(records: [transferWithProjection])))
    }

    let workBudget = sourceRecord(
        id: "work-expense",
        bookID: "work",
        typeCode: 0,
        amountText: "5.00",
        budgetExpenseCents: 500,
        flag: 1
    )
    try expectInvalid("other book cannot affect daily budget") {
        _ = try QianjiMigration.validate(data: JSONEncoder().encode(package(records: [workBudget])))
    }

    let inexact = sourceRecord(
        id: "fractional-cent",
        bookID: "daily",
        typeCode: 0,
        amountText: "1.005",
        budgetExpenseCents: 0,
        flag: 1,
        projection: QianjiMigrationProjection(income: false, amountText: "1.00")
    )
    try expectInvalid("source amount must convert exactly to cents") {
        _ = try QianjiMigration.validate(data: JSONEncoder().encode(package(records: [inexact])))
    }

    let badFlag = QianjiMigrationRecord(
        id: "bad-flag",
        bookID: "daily",
        typeCode: 0,
        occurredAt: "2026-11-04T12:00:00+08:00",
        amountText: "1.00",
        currencyCode: "CNY",
        rawJSON: "{\"extra\":{\"flag\":\"2\"}}",
        budgetExpenseCents: 0
    )
    try expectInvalid("flag must be an integer JSON number") {
        _ = try QianjiMigration.validate(data: JSONEncoder().encode(package(records: [badFlag])))
    }

    let uppercaseNamespace = QianjiMigrationPackage(
        sourceNamespace: String(repeating: "A", count: 64),
        generatedAt: "2026-11-04T12:00:00Z",
        primaryBookID: "daily",
        catalog: catalog(),
        records: [],
        metadataJSON: "{}"
    )
    try expectInvalid("namespace must be canonical lowercase hex") {
        _ = try QianjiMigration.validate(data: JSONEncoder().encode(uppercaseNamespace))
    }
}

@MainActor
private func testImportIsIdempotentAndPreservesNotes() throws {
    let defaults = UserDefaults.standard
    defaults.removeObject(forKey: "qianji.categoryCatalog.cache.v1")
    defer { defaults.removeObject(forKey: "qianji.categoryCatalog.cache.v1") }

    let context = try makeInMemoryContext()
    let manual = insert("Transaction", into: context)
    manual.setValue(UUID(), forKey: "id")
    manual.setValue(12.34, forKey: "amount")
    manual.setValue(false, forKey: "income")
    manual.setValue("same merchant and amount", forKey: "note")
    try context.save()

    let multilineNote = "第一行, \"quoted\"\r\n第二行 🌱"
    let records = [
        sourceRecord(
            id: "expense-multiline",
            bookID: "daily",
            typeCode: 0,
            amountText: "12.34",
            budgetExpenseCents: 1_234,
            categoryID: "food",
            categoryName: "餐饮",
            note: multilineNote,
            flag: 1,
            projection: QianjiMigrationProjection(income: false, amountText: "12.34")
        ),
        sourceRecord(
            id: "income-empty-note",
            bookID: "daily",
            typeCode: 1,
            amountText: "100.00",
            budgetExpenseCents: 0,
            categoryID: "salary",
            categoryName: "工资",
            note: "",
            flag: 2,
            projection: QianjiMigrationProjection(income: true, amountText: "100.00")
        ),
        sourceRecord(
            id: "expense-nil-note",
            bookID: "daily",
            typeCode: 0,
            amountText: "5.00",
            budgetExpenseCents: 0,
            categoryID: "food",
            categoryName: "餐饮",
            note: nil,
            flag: 1,
            projection: QianjiMigrationProjection(income: false, amountText: "5.00")
        ),
        sourceRecord(
            id: "transfer",
            bookID: "daily",
            typeCode: 2,
            amountText: "500.00",
            budgetExpenseCents: 0,
            categoryName: "转账",
            note: "转账原文",
            flag: 2
        ),
        sourceRecord(
            id: "refund",
            bookID: "daily",
            typeCode: 20,
            amountText: "8.50",
            budgetExpenseCents: 0,
            categoryName: "退款",
            note: "退款原文",
            flag: 1
        ),
        sourceRecord(
            id: "reimbursement-source",
            bookID: "daily",
            typeCode: 5,
            amountText: "21.50",
            budgetExpenseCents: 0,
            categoryName: "报销支出",
            note: "待报销原文",
            flag: 3
        ),
        sourceRecord(
            id: "other-book-expense",
            bookID: "work",
            typeCode: 0,
            amountText: "9.00",
            budgetExpenseCents: 0,
            categoryName: "工作餐",
            note: "工作账本原文",
            flag: 1
        ),
        sourceRecord(
            id: "unknown-type",
            bookID: "daily",
            typeCode: 99,
            amountText: "9.10",
            budgetExpenseCents: 0,
            note: "保留未知类型和原始金额",
            flag: 1
        )
    ]
    let originalPackage = package(records: records)
    let data = try JSONEncoder().encode(originalPackage)

    let pending = insert("Transaction", into: context)
    pending.setValue(UUID(), forKey: "id")
    do {
        _ = try QianjiMigration.shared.import(data: data, context: context)
        throw TestFailure.assertion("dirty context must be rejected")
    } catch QianjiMigrationError.dirtyContext { }
    context.rollback()

    let first = try QianjiMigration.shared.`import`(data: data, context: context)
    try check(first.sourceCount == 8, "all source rows are mirrored")
    try check(first.new == 8 && first.updated == 0 && first.existing == 0, "first import inserts mirrors")
    try check(first.projected == 3, "only ordinary primary-book CNY records project")
    let validatedTotal = try QianjiMigration.validate(data: data).budgetExpenseTotalCents
    try check(validatedTotal == 1_234, "only the explicit ordinary expense affects budget")

    let storedTransactions = try fetch("Transaction", from: context)
    try check(storedTransactions.count == 4, "manual transaction remains and three safe projections are added")
    let importedExpenseKey = QianjiMigration.stableKey(
        sourceNamespace: originalPackage.sourceNamespace,
        bookID: "daily",
        recordID: "expense-multiline"
    )
    guard let importedExpense = storedTransactions.first(where: {
        $0.value(forKey: "qianjiSourceKey") as? String == importedExpenseKey
    }) else { throw TestFailure.assertion("multiline expense projection is present") }
    try check(importedExpense.value(forKey: "note") as? String == multilineNote, "multiline note and punctuation stay exact")
    try check((importedExpense.value(forKey: "amount") as? NSNumber)?.doubleValue == 12.34, "projection amount remains unchanged")

    let incomeKey = QianjiMigration.stableKey(
        sourceNamespace: originalPackage.sourceNamespace,
        bookID: "daily",
        recordID: "income-empty-note"
    )
    guard let importedIncome = storedTransactions.first(where: {
        $0.value(forKey: "qianjiSourceKey") as? String == incomeKey
    }) else { throw TestFailure.assertion("income projection is present") }
    try check(importedIncome.value(forKey: "note") as? String == "", "empty note remains empty")

    let nilNoteKey = QianjiMigration.stableKey(
        sourceNamespace: originalPackage.sourceNamespace,
        bookID: "daily",
        recordID: "expense-nil-note"
    )
    guard let importedNilNote = storedTransactions.first(where: {
        $0.value(forKey: "qianjiSourceKey") as? String == nilNoteKey
    }) else { throw TestFailure.assertion("nil-note expense projection is present") }
    try check(importedNilNote.value(forKey: "note") == nil, "nil note remains nil")

    let mirrors = try fetch("QianjiSourceRecord", from: context)
    try check(mirrors.count == 8, "all ledger source records are stored")
    let byID = Dictionary(uniqueKeysWithValues: mirrors.compactMap { object -> (String, NSManagedObject)? in
        guard let id = object.value(forKey: "sourceID") as? String else { return nil }
        return (id, object)
    })
    try check(byID["expense-multiline"]?.value(forKey: "note") as? String == multilineNote, "source note is not normalized")
    try check(byID["income-empty-note"]?.value(forKey: "note") as? String == "", "source empty note is preserved")
    try check(byID["expense-nil-note"]?.value(forKey: "note") == nil, "source nil note is preserved")
    try check(byID["transfer"]?.value(forKey: "projectionID") == nil, "transfer本金 is not projected")
    try check(byID["refund"]?.value(forKey: "projectionID") == nil, "refund is not projected as income")
    try check(byID["reimbursement-source"]?.value(forKey: "projectionID") == nil, "type 5 stays as source mirror")
    try check((byID["reimbursement-source"]?.value(forKey: "budgetExcluded") as? NSNumber)?.boolValue == true, "flag mask 2 marks budget exclusion")
    try check((byID["income-empty-note"]?.value(forKey: "budgetExcluded") as? NSNumber)?.boolValue == true, "flag 2 sets budgetExcluded")
    try check((byID["expense-multiline"]?.value(forKey: "budgetExcluded") as? NSNumber)?.boolValue == false, "flag 1 does not set budgetExcluded")
    try check((byID["transfer"]?.value(forKey: "budgetExcluded") as? NSNumber)?.boolValue == true, "flag 3 includes mask 2")
    try check(byID["unknown-type"]?.value(forKey: "rawJSON") as? String == records.last?.rawJSON, "unrecognized source fields are preserved")

    let repeated = try QianjiMigration.shared.`import`(data: data, context: context)
    try check(repeated.new == 0 && repeated.updated == 0 && repeated.existing == 8, "same package is idempotent")
    try check(repeated.projected == 3, "repeat reports existing projections")
    let mirrorCountAfterRepeat = try fetch("QianjiSourceRecord", from: context).count
    let transactionCountAfterRepeat = try fetch("Transaction", from: context).count
    try check(mirrorCountAfterRepeat == 8, "repeat import does not add mirrors")
    try check(transactionCountAfterRepeat == 4, "repeat import does not add transactions")

    // A changed source snapshot updates the mirror, while a user-edited projection stays untouched.
    importedExpense.setValue("本机用户编辑", forKey: "note")
    importedExpense.setValue(88.88, forKey: "amount")
    try context.save()
    var updatedRecords = records
    updatedRecords[0] = sourceRecord(
        id: "expense-multiline",
        bookID: "daily",
        typeCode: 0,
        amountText: "12.34",
        budgetExpenseCents: 1_234,
        categoryID: "food",
        categoryName: "餐饮",
        note: "更新后的源备注\n原样留在档案",
        flag: 1,
        projection: QianjiMigrationProjection(income: false, amountText: "12.34")
    )
    let updatedData = try JSONEncoder().encode(package(records: updatedRecords))
    let updated = try QianjiMigration.shared.`import`(data: updatedData, context: context)
    try check(updated.new == 0 && updated.updated == 1 && updated.existing == 7, "changed source row updates only its mirror")
    try check(importedExpense.value(forKey: "note") as? String == "本机用户编辑", "reimport does not overwrite edited local note")
    try check((importedExpense.value(forKey: "amount") as? NSNumber)?.doubleValue == 88.88, "reimport does not overwrite edited local amount")
    let updatedMirror = try fetch("QianjiSourceRecord", from: context).first {
        $0.value(forKey: "sourceID") as? String == "expense-multiline"
    }
    try check(updatedMirror?.value(forKey: "note") as? String == "更新后的源备注\n原样留在档案", "changed source note is retained verbatim")

    let updatedRepeat = try QianjiMigration.shared.`import`(data: updatedData, context: context)
    try check(updatedRepeat.new == 0 && updatedRepeat.updated == 0 && updatedRepeat.existing == 8, "updated package is idempotent too")
    let transactionCountAfterUpdate = try fetch("Transaction", from: context).count
    try check(transactionCountAfterUpdate == 4, "source updates never duplicate projections")
}

@MainActor
private func tryImportError(
    _ expected: QianjiMigrationError,
    data: Data,
    context: NSManagedObjectContext
) throws {
    do {
        _ = try QianjiMigration.shared.`import`(data: data, context: context)
        throw TestFailure.assertion("expected import error \(expected)")
    } catch let error as QianjiMigrationError {
        try check(error == expected, "expected \(expected), got \(error)")
    }
}

private func package(records: [QianjiMigrationRecord]) -> QianjiMigrationPackage {
    QianjiMigrationPackage(
        sourceNamespace: String(repeating: "a", count: 64),
        generatedAt: "2026-11-04T12:00:00Z",
        primaryBookID: "daily",
        catalog: catalog(),
        records: records,
        metadataJSON: "{\"assets\":[{\"id\":\"asset-1\"}],\"settings\":{\"future\":true}}"
    )
}

private func catalog() -> QianjiCategorySnapshot {
    QianjiCategorySnapshot(
        complete: true,
        syncedAt: "2026-11-04T12:00:00Z",
        books: [
            QianjiBookRecord(id: "daily", name: "日常账本"),
            QianjiBookRecord(id: "work", name: "工作账本")
        ],
        categories: [
            QianjiCategoryRecord(id: "food", bookId: "daily", name: "餐饮", type: 0, sourceOrder: 1),
            QianjiCategoryRecord(id: "salary", bookId: "daily", name: "工资", type: 1, sourceOrder: 2),
            QianjiCategoryRecord(id: "food", bookId: "work", name: "工作餐", type: 0, sourceOrder: 1)
        ]
    )
}

private func sourceRecord(
    id: String,
    bookID: String,
    typeCode: Int,
    amountText: String,
    currencyCode: String = "CNY",
    budgetExpenseCents: Int64,
    categoryID: String? = nil,
    categoryName: String? = nil,
    note: String? = nil,
    flag: Int,
    projection: QianjiMigrationProjection? = nil
) -> QianjiMigrationRecord {
    let remark: Any = note.map { $0 as Any } ?? NSNull()
    let raw: [String: Any] = [
        "id": id,
        "bookId": bookID,
        "type": typeCode,
        "amount": amountText,
        "remark": remark,
        "accountId": "account-\(bookID)",
        "futureSourceField": ["preserve": true],
        "extra": ["flag": flag, "unknown": "keep-me"]
    ]
    let rawData = try! JSONSerialization.data(withJSONObject: raw, options: [.fragmentsAllowed, .sortedKeys])
    let rawJSON = String(data: rawData, encoding: .utf8)!
    return QianjiMigrationRecord(
        id: id,
        bookID: bookID,
        typeCode: typeCode,
        occurredAt: "2026-11-04T12:00:00+08:00",
        amountText: amountText,
        currencyCode: currencyCode,
        categoryID: categoryID,
        categoryName: categoryName,
        note: note,
        rawJSON: rawJSON,
        budgetExpenseCents: budgetExpenseCents,
        projection: projection
    )
}

private func makeInMemoryContext() throws -> NSManagedObjectContext {
    let model = NSManagedObjectModel()

    let category = NSEntityDescription()
    category.name = "Category"
    category.managedObjectClassName = NSStringFromClass(Category.self)
    category.properties = [
        attribute("id", .UUIDAttributeType, optional: true),
        attribute("dateCreated", .dateAttributeType, optional: true),
        attribute("income", .booleanAttributeType),
        attribute("name", .stringAttributeType, optional: true),
        attribute("emoji", .stringAttributeType, optional: true),
        attribute("colour", .stringAttributeType, optional: true),
        attribute("order", .integer64AttributeType, defaultValue: 0)
    ]

    let transaction = NSEntityDescription()
    transaction.name = "Transaction"
    transaction.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
    transaction.properties = [
        attribute("amount", .doubleAttributeType, defaultValue: 0.0),
        attribute("date", .dateAttributeType, optional: true),
        attribute("day", .dateAttributeType, optional: true),
        attribute("id", .UUIDAttributeType, optional: true),
        attribute("income", .booleanAttributeType),
        attribute("month", .dateAttributeType, optional: true),
        attribute("note", .stringAttributeType, optional: true),
        attribute("onceRecurring", .booleanAttributeType, defaultValue: false),
        attribute("recurringCoefficient", .integer16AttributeType, defaultValue: 0),
        attribute("recurringType", .integer16AttributeType, defaultValue: 0),
        attribute("qianjiSourceKey", .stringAttributeType, optional: true),
        attribute("qianjiBookID", .stringAttributeType, optional: true),
        attribute("qianjiBudgetCents", .integer64AttributeType, optional: true)
    ]

    let categoryTransactions = NSRelationshipDescription()
    categoryTransactions.name = "transactions"
    categoryTransactions.destinationEntity = transaction
    categoryTransactions.minCount = 0
    categoryTransactions.maxCount = 0
    categoryTransactions.deleteRule = .cascadeDeleteRule

    let transactionCategory = NSRelationshipDescription()
    transactionCategory.name = "category"
    transactionCategory.destinationEntity = category
    transactionCategory.minCount = 0
    transactionCategory.maxCount = 1
    transactionCategory.deleteRule = .nullifyDeleteRule
    categoryTransactions.inverseRelationship = transactionCategory
    transactionCategory.inverseRelationship = categoryTransactions
    category.properties.append(categoryTransactions)
    transaction.properties.append(transactionCategory)

    let source = NSEntityDescription()
    source.name = "QianjiSourceRecord"
    source.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
    source.properties = [
        attribute("stableKey", .stringAttributeType),
        attribute("sourceNamespace", .stringAttributeType),
        attribute("sourceID", .stringAttributeType),
        attribute("bookID", .stringAttributeType),
        attribute("typeCode", .integer64AttributeType),
        attribute("occurredAt", .dateAttributeType),
        attribute("amountText", .stringAttributeType),
        attribute("currencyCode", .stringAttributeType),
        attribute("categoryName", .stringAttributeType, optional: true),
        attribute("note", .stringAttributeType, optional: true),
        attribute("rawJSON", .stringAttributeType),
        attribute("budgetExpenseCents", .integer64AttributeType),
        attribute("budgetExcluded", .booleanAttributeType),
        attribute("projectionID", .UUIDAttributeType, optional: true)
    ]
    source.uniquenessConstraints = [["stableKey"]]

    let metadata = NSEntityDescription()
    metadata.name = "QianjiImportMetadata"
    metadata.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
    metadata.properties = [
        attribute("sourceNamespace", .stringAttributeType),
        attribute("generatedAt", .dateAttributeType),
        attribute("metadataJSON", .stringAttributeType),
        attribute("recordCount", .integer64AttributeType),
        attribute("primaryBookID", .stringAttributeType),
        attribute("packageHash", .stringAttributeType)
    ]
    metadata.uniquenessConstraints = [["sourceNamespace"]]

    model.entities = [category, transaction, source, metadata]
    let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
    try coordinator.addPersistentStore(ofType: NSInMemoryStoreType, configurationName: nil, at: nil, options: nil)

    let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
    context.persistentStoreCoordinator = coordinator
    return context
}

private func attribute(
    _ name: String,
    _ type: NSAttributeType,
    optional: Bool = false,
    defaultValue: Any? = nil
) -> NSAttributeDescription {
    let value = NSAttributeDescription()
    value.name = name
    value.attributeType = type
    value.isOptional = optional
    value.defaultValue = defaultValue
    return value
}

private func insert(_ name: String, into context: NSManagedObjectContext) -> NSManagedObject {
    let entity = NSEntityDescription.entity(forEntityName: name, in: context)!
    return NSManagedObject(entity: entity, insertInto: context)
}

private func fetch(_ name: String, from context: NSManagedObjectContext) throws -> [NSManagedObject] {
    try context.fetch(NSFetchRequest<NSManagedObject>(entityName: name))
}

let completion = DispatchSemaphore(value: 0)
Task { @MainActor in
    do {
        try runQianjiMigrationTests()
        if CommandLine.arguments.count > 1 {
            let summary = try QianjiMigration.validate(data: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
            print("PASS: real package batch validation, source=\(summary.sourceCount), projected=\(summary.projectableCount)")
        }
    } catch {
        fatalError("FAIL: \(error)")
    }
    completion.signal()
}
while completion.wait(timeout: .now()) != .success {
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
}
