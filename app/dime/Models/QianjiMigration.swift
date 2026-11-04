import Combine
import CoreFoundation
import CoreData
import CryptoKit
import Foundation

public struct QianjiMigrationPackage: Codable, Equatable {
    public let schemaVersion: Int
    public let sourceNamespace: String
    public let generatedAt: String
    public let primaryBookID: String
    public let catalog: QianjiCategorySnapshot
    public let records: [QianjiMigrationRecord]
    public let metadataJSON: String

    public init(
        schemaVersion: Int = 1,
        sourceNamespace: String,
        generatedAt: String,
        primaryBookID: String,
        catalog: QianjiCategorySnapshot,
        records: [QianjiMigrationRecord],
        metadataJSON: String
    ) {
        self.schemaVersion = schemaVersion
        self.sourceNamespace = sourceNamespace
        self.generatedAt = generatedAt
        self.primaryBookID = primaryBookID
        self.catalog = catalog
        self.records = records
        self.metadataJSON = metadataJSON
    }
}

public struct QianjiMigrationRecord: Codable, Equatable {
    public let id: String
    public let bookID: String
    public let typeCode: Int
    public let occurredAt: String
    public let amountText: String
    public let currencyCode: String
    public let categoryID: String?
    public let categoryName: String?
    public let note: String?
    public let rawJSON: String
    public let budgetExpenseCents: Int64
    public let projection: QianjiMigrationProjection?

    public init(
        id: String,
        bookID: String,
        typeCode: Int,
        occurredAt: String,
        amountText: String,
        currencyCode: String,
        categoryID: String? = nil,
        categoryName: String? = nil,
        note: String? = nil,
        rawJSON: String,
        budgetExpenseCents: Int64,
        projection: QianjiMigrationProjection? = nil
    ) {
        self.id = id
        self.bookID = bookID
        self.typeCode = typeCode
        self.occurredAt = occurredAt
        self.amountText = amountText
        self.currencyCode = currencyCode
        self.categoryID = categoryID
        self.categoryName = categoryName
        self.note = note
        self.rawJSON = rawJSON
        self.budgetExpenseCents = budgetExpenseCents
        self.projection = projection
    }
}

public struct QianjiMigrationProjection: Codable, Equatable {
    public let income: Bool
    public let amountText: String

    public init(income: Bool, amountText: String) {
        self.income = income
        self.amountText = amountText
    }
}

public struct QianjiMigrationReport: Equatable {
    public let sourceCount: Int
    public let new: Int
    public let updated: Int
    public let existing: Int
    /// Number of input rows currently linked to a native Transaction, new or existing.
    public let projected: Int

    public init(sourceCount: Int, new: Int, updated: Int, existing: Int, projected: Int) {
        self.sourceCount = sourceCount
        self.new = new
        self.updated = updated
        self.existing = existing
        self.projected = projected
    }
}

public struct QianjiMigrationValidationSummary: Equatable {
    public let sourceCount: Int
    public let projectableCount: Int
    public let budgetExpenseTotalCents: Int64

    public init(sourceCount: Int, projectableCount: Int, budgetExpenseTotalCents: Int64) {
        self.sourceCount = sourceCount
        self.projectableCount = projectableCount
        self.budgetExpenseTotalCents = budgetExpenseTotalCents
    }
}

public enum QianjiMigrationError: Error, Equatable, LocalizedError {
    case unsupportedSchema(Int)
    case invalidNamespace
    case invalidPackage(String)
    case invalidRecord(row: Int, reason: String)
    case duplicateSourceIdentity(row: Int)
    case dirtyContext
    case unsupportedContext
    case storageModelMissing(String)
    case duplicateStoredIdentity
    case sourceIdentityConflict
    case importAlreadyRunning
    case arithmeticOverflow
    case persistence(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchema(let version):
            return "钱迹迁移文件版本 \(version) 不受支持。"
        case .invalidNamespace:
            return "钱迹迁移文件的来源标识无效。"
        case .invalidPackage(let reason):
            return "钱迹迁移文件无效：\(reason)"
        case .invalidRecord(let row, let reason):
            return "第 \(row) 条钱迹记录无效：\(reason)"
        case .duplicateSourceIdentity(let row):
            return "钱迹迁移文件第 \(row) 条记录的源 ID 重复。"
        case .dirtyContext:
            return "本地账本有未保存的修改，请先保存或取消后再导入。"
        case .unsupportedContext:
            return "导入需要使用本机主账本上下文。"
        case .storageModelMissing(let name):
            return "本机账本模型缺少迁移字段：\(name)。"
        case .duplicateStoredIdentity:
            return "本机发现重复的钱迹迁移记录，已停止导入以保护账单。"
        case .sourceIdentityConflict:
            return "钱迹源记录与本机已有记录冲突，已停止导入。"
        case .importAlreadyRunning:
            return "钱迹账单正在导入，请稍后重试。"
        case .arithmeticOverflow:
            return "钱迹预算金额超出本机可安全计算的范围。"
        case .persistence(let message):
            return "钱迹数据未能完整保存：\(message)"
        }
    }
}

@MainActor
public final class QianjiMigration: ObservableObject {
    public static let shared = QianjiMigration()

    public static let schemaVersion = 1
    public static let recognizedTypeCodes: Set<Int> = [0, 1, 2, 5, 7, 20, 21]
    public static let maximumReasonableCents = Int64.max
    public static let budgetExclusionMask: Int64 = 2

    @Published public private(set) var isImporting = false
    @Published public private(set) var status = ""
    @Published public private(set) var error: String?

    private init() {}

    /// Pure validation entry point used by the import preview and the standalone fixture.
    public static func validate(data: Data) throws -> QianjiMigrationValidationSummary {
        let plan = try makePlan(data: data)
        return QianjiMigrationValidationSummary(
            sourceCount: plan.records.count,
            projectableCount: plan.records.filter { $0.source.projection != nil }.count,
            budgetExpenseTotalCents: plan.budgetExpenseTotalCents
        )
    }

    /// Stable identity is scoped to the source namespace, book, and original bill ID.
    public static func stableKey(sourceNamespace: String, bookID: String, recordID: String) -> String {
        let identity = "\(sourceNamespace.lowercased())\u{0}\(bookID)\u{0}\(recordID)"
        return hex(SHA256.hash(data: Data(identity.utf8)))
    }

    public func `import`(data: Data, context: NSManagedObjectContext) throws -> QianjiMigrationReport {
        guard !isImporting else { throw QianjiMigrationError.importAlreadyRunning }
        isImporting = true
        error = nil
        status = "正在校验钱迹迁移文件。"
        defer { isImporting = false }

        do {
            guard context.parent == nil, context.persistentStoreCoordinator != nil else {
                throw QianjiMigrationError.unsupportedContext
            }
            guard !context.hasChanges else { throw QianjiMigrationError.dirtyContext }
            try validateStorageModel(context: context)

            let plan = try Self.makePlan(data: data)
            status = "正在同步分类目录并保存账单。"

            let catalog = QianjiCategoryCatalog.shared
            try catalog.apply(snapshot: plan.package.catalog, context: context, refreshHistoryUsage: false)

            let selectionToRestore = catalog.selectedBookID
            guard catalog.selectBook(id: plan.package.primaryBookID) else {
                throw QianjiMigrationError.invalidPackage("主账本不在有效分类目录中。")
            }
            defer { _ = catalog.selectBook(id: selectionToRestore) }

            let report = try commit(plan: plan, context: context)
            _ = catalog.refreshUsage(context: context)
            status = "导入完成：新记录 \(report.new) 条，更新 \(report.updated) 条，已有 \(report.existing) 条。"
            error = nil
            return report
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            self.error = message
            status = "导入失败。"
            throw error
        }
    }

    /// Reads only Documents/QianjiMigrationPackage.json. The file is removed only after a full save.
    public func bootstrapIfPresent(context: NSManagedObjectContext) async {
        guard !isImporting else { return }
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            error = "无法访问本机文稿目录。"
            status = "导入失败。"
            return
        }

        let url = documents.appendingPathComponent("QianjiMigrationPackage.json", isDirectory: false)
        guard FileManager.default.fileExists(atPath: url.path) else { return }

        do {
            let data = try Data(contentsOf: url)
            _ = try self.`import`(data: data, context: context)
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                self.error = "账单已经保存，但导入文件无法删除；下次启动会安全地识别重复记录。"
                status = "导入完成，待清理导入文件。"
            }
        } catch {
            // The source package remains available for a corrected retry.
        }
    }

    private struct PlannedRecord {
        let source: QianjiMigrationRecord
        let stableKey: String
        let projectionUUID: UUID
        let occurredAt: Date
        let day: Date
        let month: Date
        let projectionCents: Int64?
        let budgetExcluded: Bool
    }

    private struct ImportPlan {
        let package: QianjiMigrationPackage
        let generatedAt: Date
        let packageHash: String
        let records: [PlannedRecord]
        let budgetExpenseTotalCents: Int64
    }

    private static func makePlan(data: Data) throws -> ImportPlan {
        let package: QianjiMigrationPackage
        do {
            package = try JSONDecoder().decode(QianjiMigrationPackage.self, from: data)
        } catch {
            throw QianjiMigrationError.invalidPackage("JSON 格式或必需字段不完整。")
        }

        guard package.schemaVersion == schemaVersion else {
            throw QianjiMigrationError.unsupportedSchema(package.schemaVersion)
        }
        guard isLowercaseSHA256(package.sourceNamespace) else {
            throw QianjiMigrationError.invalidNamespace
        }
        guard !package.primaryBookID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw QianjiMigrationError.invalidPackage("主账本 ID 为空。")
        }
        guard isValidJSON(package.metadataJSON) else {
            throw QianjiMigrationError.invalidPackage("扩展资料不是有效 JSON。")
        }

        let categoryIndex: QianjiCategoryIndex
        do {
            categoryIndex = try package.catalog.validatedIndex()
        } catch {
            throw QianjiMigrationError.invalidPackage("分类目录不完整或无效。")
        }
        guard package.catalog.books.contains(where: { $0.id == package.primaryBookID }) else {
            throw QianjiMigrationError.invalidPackage("主账本不在分类目录中。")
        }

        let generatedAt = try parseISO8601(package.generatedAt, field: "生成时间")
        let packageHash = hex(SHA256.hash(data: data))
        var seenKeys = Set<String>()
        var plannedRecords: [PlannedRecord] = []
        plannedRecords.reserveCapacity(package.records.count)
        var budgetTotal: Int64 = 0

        for (index, record) in package.records.enumerated() {
            let row = index + 1
            try validateRequiredText(record.id, row: row, field: "源记录 ID")
            try validateRequiredText(record.bookID, row: row, field: "账本 ID")
            guard package.catalog.books.contains(where: { $0.id == record.bookID }) else {
                throw QianjiMigrationError.invalidRecord(row: row, reason: "账本不在目录中。")
            }
            guard record.currencyCode.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil else {
                throw QianjiMigrationError.invalidRecord(row: row, reason: "币种代码无效。")
            }
            guard isValidJSON(record.rawJSON) else {
                throw QianjiMigrationError.invalidRecord(row: row, reason: "原始记录不是有效 JSON。")
            }
            let budgetExcluded = try parseBudgetExcluded(from: record.rawJSON, row: row)
            guard record.budgetExpenseCents >= 0,
                  record.budgetExpenseCents <= maximumReasonableCents else {
                throw QianjiMigrationError.invalidRecord(row: row, reason: "预算支出金额超出安全范围。")
            }

            let occurredAt = try parseISO8601(record.occurredAt, field: "发生时间", row: row)
            let stableKey = Self.stableKey(
                sourceNamespace: package.sourceNamespace,
                bookID: record.bookID,
                recordID: record.id
            )
            guard seenKeys.insert(stableKey).inserted else {
                throw QianjiMigrationError.duplicateSourceIdentity(row: row)
            }

            let sourceNeedsCentComparison = record.projection != nil || record.budgetExpenseCents > 0
            let sourceAbsoluteCents: Int64?
            if sourceNeedsCentComparison {
                let amount = try parseCents(record.amountText, allowNegative: true, row: row, field: "源金额")
                guard amount != 0 else {
                    throw QianjiMigrationError.invalidRecord(row: row, reason: "有统计影响的源金额必须大于零。")
                }
                sourceAbsoluteCents = amount == Int64.min ? nil : abs(amount)
                guard sourceAbsoluteCents != nil else {
                    throw QianjiMigrationError.invalidRecord(row: row, reason: "源金额超出安全范围。")
                }
            } else {
                sourceAbsoluteCents = nil
            }

            if record.budgetExpenseCents > 0 {
                guard record.bookID == package.primaryBookID,
                      record.currencyCode == "CNY",
                      record.typeCode == 0 || record.typeCode == 5,
                      let sourceAbsoluteCents,
                      record.budgetExpenseCents <= sourceAbsoluteCents else {
                    throw QianjiMigrationError.invalidRecord(row: row, reason: "预算支出只能来自主账本、人民币、明确支出，且不能超过源金额。")
                }
            }

            let projectionCents: Int64?
            if let projection = record.projection {
                guard record.typeCode == 0 || record.typeCode == 1 else {
                    throw QianjiMigrationError.invalidRecord(row: row, reason: "该源类型不能投影为普通收支。")
                }
                guard record.bookID == package.primaryBookID, record.currencyCode == "CNY" else {
                    throw QianjiMigrationError.invalidRecord(row: row, reason: "只有主账本人民币记录可以投影。")
                }
                guard projection.income == (record.typeCode == 1) else {
                    throw QianjiMigrationError.invalidRecord(row: row, reason: "投影收支方向与源类型不一致。")
                }
                let amount = try parseCents(projection.amountText, allowNegative: false, row: row, field: "投影金额")
                guard amount > 0, let sourceAbsoluteCents, amount <= sourceAbsoluteCents else {
                    throw QianjiMigrationError.invalidRecord(row: row, reason: "投影金额必须为正数且不能超过源金额。")
                }
                guard projection.income || record.budgetExpenseCents <= amount else {
                    throw QianjiMigrationError.invalidRecord(row: row, reason: "预算支出不能超过本地账单金额。")
                }
                if projection.income, record.budgetExpenseCents != 0 {
                    throw QianjiMigrationError.invalidRecord(row: row, reason: "收入记录不能计入预算支出。")
                }
                if let categoryID = record.categoryID,
                   let category = categoryIndex.record(bookID: record.bookID, categoryID: categoryID),
                   category.income != projection.income {
                    throw QianjiMigrationError.invalidRecord(row: row, reason: "分类方向与投影收支方向不一致。")
                }
                _ = try doubleAmount(fromCents: amount, row: row)
                projectionCents = amount
            } else {
                projectionCents = nil
            }

            if record.typeCode == 1, record.budgetExpenseCents != 0 {
                throw QianjiMigrationError.invalidRecord(row: row, reason: "收入记录不能计入预算支出。")
            }
            if record.typeCode == 5, record.projection != nil {
                throw QianjiMigrationError.invalidRecord(row: row, reason: "待报销支出只保留源镜像，不投影为普通账单。")
            }
            if record.typeCode != 0 && record.typeCode != 5 && record.budgetExpenseCents != 0 {
                throw QianjiMigrationError.invalidRecord(row: row, reason: "该源类型不能计入日常预算。")
            }
            if record.typeCode != 0 && record.typeCode != 1 && record.projection != nil {
                throw QianjiMigrationError.invalidRecord(row: row, reason: "未知或特殊源类型只能保留在源镜像中。")
            }

            let day = shanghaiCalendar().startOfDay(for: occurredAt)
            guard let month = shanghaiCalendar().dateInterval(of: .month, for: occurredAt)?.start else {
                throw QianjiMigrationError.invalidRecord(row: row, reason: "发生时间无法归入月份。")
            }
            let projectionUUID = uuid(fromSHA256Hex: stableKey)
            plannedRecords.append(PlannedRecord(
                source: record,
                stableKey: stableKey,
                projectionUUID: projectionUUID,
                occurredAt: occurredAt,
                day: day,
                month: month,
                projectionCents: projectionCents,
                budgetExcluded: budgetExcluded
            ))
            let sum = budgetTotal.addingReportingOverflow(record.budgetExpenseCents)
            guard !sum.overflow else { throw QianjiMigrationError.arithmeticOverflow }
            budgetTotal = sum.partialValue
        }

        return ImportPlan(
            package: package,
            generatedAt: generatedAt,
            packageHash: packageHash,
            records: plannedRecords,
            budgetExpenseTotalCents: budgetTotal
        )
    }

    private func commit(plan: ImportPlan, context: NSManagedObjectContext) throws -> QianjiMigrationReport {
        guard !context.hasChanges else { throw QianjiMigrationError.dirtyContext }

        let child = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        child.parent = context
        var result: Result<QianjiMigrationReport, Error>!

        child.performAndWait {
            do {
                let sourceRecords = try child.fetch(NSFetchRequest<NSManagedObject>(entityName: "QianjiSourceRecord"))
                var sourceByKey: [String: NSManagedObject] = [:]
                for source in sourceRecords {
                    guard let key = source.value(forKey: "stableKey") as? String, !key.isEmpty else {
                        throw QianjiMigrationError.duplicateStoredIdentity
                    }
                    guard sourceByKey[key] == nil else { throw QianjiMigrationError.duplicateStoredIdentity }
                    sourceByKey[key] = source
                }

                let transactionRequest = NSFetchRequest<NSManagedObject>(entityName: "Transaction")
                let localTransactions = try child.fetch(transactionRequest)
                var projectionsByKey: [String: NSManagedObject] = [:]
                var localTransactionIDs = Set<UUID>()
                for transaction in localTransactions {
                    if let id = transaction.value(forKey: "id") as? UUID {
                        localTransactionIDs.insert(id)
                    }
                    guard let key = transaction.value(forKey: "qianjiSourceKey") as? String else { continue }
                    guard !key.isEmpty, projectionsByKey[key] == nil else {
                        throw QianjiMigrationError.duplicateStoredIdentity
                    }
                    projectionsByKey[key] = transaction
                }

                let metadataRecords = try child.fetch(NSFetchRequest<NSManagedObject>(entityName: "QianjiImportMetadata"))
                let namespace = plan.package.sourceNamespace
                let matchingMetadata = metadataRecords.filter {
                    ($0.value(forKey: "sourceNamespace") as? String) == namespace
                }
                guard matchingMetadata.count <= 1 else { throw QianjiMigrationError.duplicateStoredIdentity }

                var newCount = 0
                var updatedCount = 0
                var existingCount = 0
                var projectedCount = 0

                for planned in plan.records {
                    let record = planned.source
                    let original = sourceByKey[planned.stableKey]
                    let source = original ?? insert("QianjiSourceRecord", into: child)
                    if original == nil { newCount += 1 }

                    let changed = original.map { !sourceMatches($0, planned: planned, namespace: namespace) } ?? true
                    if original != nil {
                        if changed { updatedCount += 1 } else { existingCount += 1 }
                    }

                    source.setValue(planned.stableKey, forKey: "stableKey")
                    source.setValue(namespace, forKey: "sourceNamespace")
                    source.setValue(record.id, forKey: "sourceID")
                    source.setValue(record.bookID, forKey: "bookID")
                    source.setValue(Int64(record.typeCode), forKey: "typeCode")
                    source.setValue(planned.occurredAt, forKey: "occurredAt")
                    source.setValue(record.amountText, forKey: "amountText")
                    source.setValue(record.currencyCode, forKey: "currencyCode")
                    source.setValue(record.categoryName, forKey: "categoryName")
                    source.setValue(record.note, forKey: "note")
                    source.setValue(record.rawJSON, forKey: "rawJSON")
                    source.setValue(record.budgetExpenseCents, forKey: "budgetExpenseCents")
                    source.setValue(planned.budgetExcluded, forKey: "budgetExcluded")

                    var projectedTransaction = projectionsByKey[planned.stableKey]
                    if projectedTransaction == nil,
                       (source.value(forKey: "projectionID") as? UUID) == nil,
                       record.projection != nil {
                        guard !localTransactionIDs.contains(planned.projectionUUID) else {
                            throw QianjiMigrationError.sourceIdentityConflict
                        }
                        projectedTransaction = try createProjection(for: planned, in: child)
                        if let projectedTransaction {
                            projectionsByKey[planned.stableKey] = projectedTransaction
                            localTransactionIDs.insert(planned.projectionUUID)
                        }
                    }

                    if let transaction = projectedTransaction {
                        let transactionKey = transaction.value(forKey: "qianjiSourceKey") as? String
                        guard transactionKey == planned.stableKey else {
                            throw QianjiMigrationError.sourceIdentityConflict
                        }
                        source.setValue(transaction.value(forKey: "id") as? UUID, forKey: "projectionID")
                        projectedCount += 1
                    }
                }

                let metadata: NSManagedObject
                if let existing = matchingMetadata.first {
                    metadata = existing
                } else {
                    metadata = insert("QianjiImportMetadata", into: child)
                }
                metadata.setValue(namespace, forKey: "sourceNamespace")
                metadata.setValue(plan.generatedAt, forKey: "generatedAt")
                metadata.setValue(plan.package.metadataJSON, forKey: "metadataJSON")
                metadata.setValue(Int64(plan.records.count), forKey: "recordCount")
                metadata.setValue(plan.package.primaryBookID, forKey: "primaryBookID")
                metadata.setValue(plan.packageHash, forKey: "packageHash")

                try child.save()
                do {
                    try context.save()
                } catch {
                    child.rollback()
                    context.rollback()
                    throw QianjiMigrationError.persistence("本机主账本保存失败；本批账单已回滚。")
                }

                result = .success(QianjiMigrationReport(
                    sourceCount: plan.records.count,
                    new: newCount,
                    updated: updatedCount,
                    existing: existingCount,
                    projected: projectedCount
                ))
            } catch {
                child.rollback()
                result = .failure(error)
            }
        }

        return try result.get()
    }

    private func createProjection(
        for planned: PlannedRecord,
        in context: NSManagedObjectContext
    ) throws -> NSManagedObject {
        guard let projection = planned.source.projection,
              let projectionCents = planned.projectionCents else {
            throw QianjiMigrationError.sourceIdentityConflict
        }

        let id = planned.projectionUUID
        let transaction = insert("Transaction", into: context)
        transaction.setValue(id, forKey: "id")
        transaction.setValue(planned.occurredAt, forKey: "date")
        transaction.setValue(planned.day, forKey: "day")
        transaction.setValue(planned.month, forKey: "month")
        transaction.setValue(projection.income, forKey: "income")
        transaction.setValue(Double(projectionCents) / 100.0, forKey: "amount")
        // Preserve source remarks byte-for-byte at the String level: nil, empty, and multiline differ.
        transaction.setValue(planned.source.note, forKey: "note")
        transaction.setValue(false, forKey: "onceRecurring")
        transaction.setValue(Int16(0), forKey: "recurringType")
        transaction.setValue(Int16(1), forKey: "recurringCoefficient")
        transaction.setValue(planned.stableKey, forKey: "qianjiSourceKey")
        transaction.setValue(planned.source.bookID, forKey: "qianjiBookID")
        transaction.setValue(NSNumber(value: planned.source.budgetExpenseCents), forKey: "qianjiBudgetCents")

        if let categoryID = planned.source.categoryID,
           let categoryRecord = QianjiCategoryCatalog.shared.record(
                bookID: planned.source.bookID,
                categoryID: categoryID
           ) {
            let category = try QianjiCategoryCatalog.shared.managedCategory(for: categoryRecord, context: context)
            transaction.setValue(category, forKey: "category")
        }
        return transaction
    }

    private func sourceMatches(_ object: NSManagedObject, planned: PlannedRecord, namespace: String) -> Bool {
        let record = planned.source
        return object.value(forKey: "stableKey") as? String == planned.stableKey
            && object.value(forKey: "sourceNamespace") as? String == namespace
            && object.value(forKey: "sourceID") as? String == record.id
            && object.value(forKey: "bookID") as? String == record.bookID
            && (object.value(forKey: "typeCode") as? NSNumber)?.int64Value == Int64(record.typeCode)
            && object.value(forKey: "occurredAt") as? Date == planned.occurredAt
            && object.value(forKey: "amountText") as? String == record.amountText
            && object.value(forKey: "currencyCode") as? String == record.currencyCode
            && object.value(forKey: "categoryName") as? String == record.categoryName
            && object.value(forKey: "note") as? String == record.note
            && object.value(forKey: "rawJSON") as? String == record.rawJSON
            && (object.value(forKey: "budgetExpenseCents") as? NSNumber)?.int64Value == record.budgetExpenseCents
            && (object.value(forKey: "budgetExcluded") as? NSNumber)?.boolValue == planned.budgetExcluded
    }

    private func validateStorageModel(context: NSManagedObjectContext) throws {
        guard let model = context.persistentStoreCoordinator?.managedObjectModel else {
            throw QianjiMigrationError.unsupportedContext
        }
        let required: [String: Set<String>] = [
            "QianjiSourceRecord": [
                "stableKey", "sourceNamespace", "sourceID", "bookID", "typeCode", "occurredAt",
                "amountText", "currencyCode", "categoryName", "note", "rawJSON", "budgetExpenseCents", "budgetExcluded", "projectionID"
            ],
            "QianjiImportMetadata": [
                "sourceNamespace", "generatedAt", "metadataJSON", "recordCount", "primaryBookID", "packageHash"
            ],
            "Transaction": [
                "id", "date", "day", "month", "income", "amount", "note", "onceRecurring",
                "recurringType", "recurringCoefficient", "qianjiSourceKey", "qianjiBookID", "qianjiBudgetCents", "category"
            ]
        ]
        for (entityName, attributes) in required {
            guard let entity = model.entitiesByName[entityName] else {
                throw QianjiMigrationError.storageModelMissing(entityName)
            }
            for attribute in attributes where entity.attributesByName[attribute] == nil
                && entity.relationshipsByName[attribute] == nil {
                throw QianjiMigrationError.storageModelMissing("\(entityName).\(attribute)")
            }
        }
    }

    private func insert(_ entityName: String, into context: NSManagedObjectContext) -> NSManagedObject {
        let entity = NSEntityDescription.entity(forEntityName: entityName, in: context)!
        return NSManagedObject(entity: entity, insertInto: context)
    }

    private static func parseISO8601(_ value: String, field: String, row: Int? = nil) throws -> Date {
        let options: [ISO8601DateFormatter.Options] = [
            [.withInternetDateTime, .withFractionalSeconds],
            [.withInternetDateTime]
        ]
        for option in options {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = option
            if let date = formatter.date(from: value) { return date }
        }
        if let row {
            throw QianjiMigrationError.invalidRecord(row: row, reason: "\(field)不是带时区的 ISO 日期。")
        }
        throw QianjiMigrationError.invalidPackage("\(field)不是带时区的 ISO 日期。")
    }

    private static func parseCents(_ value: String, allowNegative: Bool, row: Int, field: String) throws -> Int64 {
        guard value.range(of: allowNegative ? "^-?(0|[1-9][0-9]*)(\\.[0-9]{1,2})?$" : "^(0|[1-9][0-9]*)(\\.[0-9]{1,2})?$", options: .regularExpression) != nil,
              let decimal = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")) else {
            throw QianjiMigrationError.invalidRecord(row: row, reason: "\(field)必须是最多两位小数的纯数字。")
        }

        let magnitude = decimal < 0 ? -decimal : decimal
        var scaled = magnitude * Decimal(100)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        guard rounded == scaled else {
            throw QianjiMigrationError.invalidRecord(row: row, reason: "\(field)不能精确换算为分。")
        }
        let number = NSDecimalNumber(decimal: rounded)
        guard number != NSDecimalNumber.notANumber,
              number.compare(NSDecimalNumber(value: maximumReasonableCents)) != .orderedDescending else {
            throw QianjiMigrationError.invalidRecord(row: row, reason: "\(field)超出安全范围。")
        }
        let cents = number.int64Value
        guard NSDecimalNumber(value: cents).compare(number) == .orderedSame else {
            throw QianjiMigrationError.invalidRecord(row: row, reason: "\(field)超出安全范围。")
        }
        return cents
    }

    private static func doubleAmount(fromCents cents: Int64, row: Int) throws -> Double {
        let amount = Double(cents) / 100.0
        guard amount.isFinite,
              let roundTrip = Int64(exactly: (amount * 100.0).rounded()),
              roundTrip == cents else {
            throw QianjiMigrationError.invalidRecord(row: row, reason: "金额无法由本地账单精确保留到分。")
        }
        return amount
    }

    private static func validateRequiredText(_ value: String, row: Int, field: String) throws {
        guard !value.isEmpty,
              value == value.trimmingCharacters(in: .whitespacesAndNewlines) else {
            throw QianjiMigrationError.invalidRecord(row: row, reason: "\(field)为空或含首尾空格。")
        }
    }

    private static func isLowercaseSHA256(_ value: String) -> Bool {
        value.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil
    }

    private static func isValidJSON(_ value: String) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }
        return (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) != nil
    }

    private static func parseBudgetExcluded(from rawJSON: String, row: Int) throws -> Bool {
        guard let data = rawJSON.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data, options: []),
              let object = root as? [String: Any] else {
            throw QianjiMigrationError.invalidRecord(row: row, reason: "原始 JSON 必须为对象。")
        }
        guard let extraValue = object["extra"], !(extraValue is NSNull) else { return false }
        guard let extra = extraValue as? [String: Any] else {
            throw QianjiMigrationError.invalidRecord(row: row, reason: "原始 extra 必须为对象。")
        }
        guard let value = extra["flag"], !(value is NSNull) else { return false }
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              let flag = Int64(number.stringValue), flag >= 0,
              String(flag) == number.stringValue else {
            throw QianjiMigrationError.invalidRecord(row: row, reason: "原始 extra.flag 必须为非负整数。")
        }
        return flag & budgetExclusionMask != 0
    }

    private static func shanghaiCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func uuid(fromSHA256Hex hex: String) -> UUID {
        let bytes = stride(from: 0, to: hex.count, by: 2).compactMap { offset -> UInt8? in
            let start = hex.index(hex.startIndex, offsetBy: offset)
            let end = hex.index(start, offsetBy: 2)
            return UInt8(hex[start ..< end], radix: 16)
        }
        var tuple = Array(bytes.prefix(16))
        tuple[6] = (tuple[6] & 0x0f) | 0x50
        tuple[8] = (tuple[8] & 0x3f) | 0x80
        return UUID(uuid: (
            tuple[0], tuple[1], tuple[2], tuple[3], tuple[4], tuple[5], tuple[6], tuple[7],
            tuple[8], tuple[9], tuple[10], tuple[11], tuple[12], tuple[13], tuple[14], tuple[15]
        ))
    }
}
