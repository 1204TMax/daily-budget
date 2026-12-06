import Combine
import Foundation

enum QianjiFixedExpense {
    static let categoryNames = ["话费网费", "住房", "车贷", "社保", "水电煤"]

    static func contains(_ name: String) -> Bool {
        categoryName(for: name) != nil
    }

    static func categoryName(for name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed.lowercased() {
        case "rent": return "住房"
        case "utilities": return "水电煤"
        default: return categoryNames.contains(trimmed) ? trimmed : nil
        }
    }
}

public struct QianjiBookRecord: Codable, Equatable, Identifiable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct QianjiCategoryRecord: Codable, Equatable, Identifiable {
    public let id: String
    public let bookId: String
    public let name: String
    public let parentId: String?
    public let type: Int?
    public let sourceOrder: Int
    public let icon: String?
    public let color: String?

    public init(
        id: String,
        bookId: String,
        name: String,
        parentId: String? = nil,
        type: Int?,
        sourceOrder: Int,
        icon: String? = nil,
        color: String? = nil
    ) {
        self.id = id
        self.bookId = bookId
        self.name = name
        self.parentId = parentId
        self.type = type
        self.sourceOrder = sourceOrder
        self.icon = icon
        self.color = color
    }

    public var income: Bool? {
        switch type {
        case 0: return false
        case 1: return true
        default: return nil
        }
    }

    public var isCatchAll: Bool {
        parentId == nil && (name == "其他" || name == "其它")
    }

    var fixedExpenseName: String? {
        guard income == false else { return nil }
        return QianjiFixedExpense.categoryName(for: name)
    }

    var isAlwaysAvailable: Bool {
        isCatchAll || fixedExpenseName != nil
    }
}

public struct QianjiCategorySnapshot: Codable, Equatable {
    public let schemaVersion: Int
    public let complete: Bool
    public let syncedAt: String?
    public let books: [QianjiBookRecord]
    public let categories: [QianjiCategoryRecord]

    public init(
        schemaVersion: Int = 1,
        complete: Bool,
        syncedAt: String? = nil,
        books: [QianjiBookRecord],
        categories: [QianjiCategoryRecord]
    ) {
        self.schemaVersion = schemaVersion
        self.complete = complete
        self.syncedAt = syncedAt
        self.books = books
        self.categories = categories
    }

    public static func decodeAndValidate(_ data: Data) throws -> QianjiCategorySnapshot {
        let snapshot = try JSONDecoder().decode(QianjiCategorySnapshot.self, from: data)
        _ = try snapshot.validatedIndex()
        return snapshot
    }

    public func validatedIndex() throws -> QianjiCategoryIndex {
        guard schemaVersion == 1 else { throw QianjiCategoryCatalogError.unsupportedSchema(schemaVersion) }
        guard complete else { throw QianjiCategoryCatalogError.incompleteSnapshot }

        var booksByID: [String: QianjiBookRecord] = [:]
        for book in books {
            guard Self.hasText(book.id), Self.hasText(book.name) else {
                throw QianjiCategoryCatalogError.emptyBookField
            }
            guard booksByID[book.id] == nil else {
                throw QianjiCategoryCatalogError.duplicateBookID(book.id)
            }
            booksByID[book.id] = book
        }

        var categoriesByIdentity: [QianjiCategoryIdentity: QianjiCategoryRecord] = [:]
        for category in categories {
            guard Self.hasText(category.id), Self.hasText(category.bookId), Self.hasText(category.name) else {
                throw QianjiCategoryCatalogError.emptyCategoryField(category.id)
            }
            guard booksByID[category.bookId] != nil else {
                throw QianjiCategoryCatalogError.unknownBook(category.bookId)
            }
            guard let type = category.type, type == 0 || type == 1 else {
                throw QianjiCategoryCatalogError.unknownCategoryType(category.id, category.type)
            }
            if let parentId = category.parentId, !Self.hasText(parentId) {
                throw QianjiCategoryCatalogError.emptyParentID(category.id)
            }

            let identity = QianjiCategoryIdentity(bookID: category.bookId, categoryID: category.id)
            guard categoriesByIdentity[identity] == nil else {
                throw QianjiCategoryCatalogError.duplicateCategoryID(category.bookId, category.id)
            }
            categoriesByIdentity[identity] = category
        }

        for category in categories {
            guard let parentID = category.parentId else { continue }
            let parentIdentity = QianjiCategoryIdentity(bookID: category.bookId, categoryID: parentID)
            guard categoriesByIdentity[parentIdentity] != nil else {
                throw QianjiCategoryCatalogError.orphanCategory(category.bookId, category.id, parentID)
            }
        }

        for category in categories {
            var current = category
            var depth = 1
            var path = Set<QianjiCategoryIdentity>()

            while true {
                let identity = QianjiCategoryIdentity(bookID: current.bookId, categoryID: current.id)
                guard path.insert(identity).inserted else {
                    throw QianjiCategoryCatalogError.categoryCycle(category.bookId, category.id)
                }
                guard let parentID = current.parentId else { break }
                depth += 1
                guard depth <= Self.maximumHierarchyDepth else {
                    throw QianjiCategoryCatalogError.hierarchyTooDeep(
                        category.bookId,
                        category.id,
                        Self.maximumHierarchyDepth
                    )
                }
                let parentIdentity = QianjiCategoryIdentity(bookID: current.bookId, categoryID: parentID)
                guard let parent = categoriesByIdentity[parentIdentity] else {
                    throw QianjiCategoryCatalogError.orphanCategory(current.bookId, current.id, parentID)
                }
                current = parent
            }
        }

        return QianjiCategoryIndex(snapshot: self, categoriesByIdentity: categoriesByIdentity)
    }

    public static let maximumHierarchyDepth = 16

    private static func hasText(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct QianjiCategoryIdentity: Codable, Hashable {
    public let bookID: String
    public let categoryID: String

    public init(bookID: String, categoryID: String) {
        self.bookID = bookID
        self.categoryID = categoryID
    }
}

public struct QianjiCategoryIndex {
    public let snapshot: QianjiCategorySnapshot
    public let allCategories: [QianjiCategoryRecord]
    private let categoriesByIdentity: [QianjiCategoryIdentity: QianjiCategoryRecord]
    private let childrenByParent: [QianjiCategoryIdentity: [QianjiCategoryRecord]]
    private let bookPositions: [String: Int]

    fileprivate init(
        snapshot: QianjiCategorySnapshot,
        categoriesByIdentity: [QianjiCategoryIdentity: QianjiCategoryRecord]
    ) {
        self.snapshot = snapshot
        self.categoriesByIdentity = categoriesByIdentity
        self.bookPositions = Dictionary(
            uniqueKeysWithValues: snapshot.books.enumerated().map { ($0.element.id, $0.offset) }
        )

        var childBuckets: [QianjiCategoryIdentity: [QianjiCategoryRecord]] = [:]
        for category in snapshot.categories {
            if let parentID = category.parentId {
                let parent = QianjiCategoryIdentity(bookID: category.bookId, categoryID: parentID)
                childBuckets[parent, default: []].append(category)
            }
        }
        self.childrenByParent = childBuckets
        self.allCategories = Self.sorted(snapshot.categories, bookPositions: bookPositions)
    }

    public var preferredBookID: String? {
        snapshot.books.first(where: { $0.name == "日常账本" })?.id
            ?? snapshot.books.first(where: { $0.name == "日常" })?.id
            ?? snapshot.books.first?.id
    }

    public func roots(bookID: String, income: Bool) -> [QianjiCategoryRecord] {
        Self.sorted(
            snapshot.categories.filter {
                $0.bookId == bookID && $0.parentId == nil && $0.type == (income ? 1 : 0)
            },
            bookPositions: bookPositions
        )
    }

    public func children(of category: QianjiCategoryRecord) -> [QianjiCategoryRecord] {
        let identity = QianjiCategoryIdentity(bookID: category.bookId, categoryID: category.id)
        guard categoriesByIdentity[identity] != nil else { return [] }
        return Self.sorted(childrenByParent[identity] ?? [], bookPositions: bookPositions)
    }

    public func children(bookID: String, parentID: String) -> [QianjiCategoryRecord] {
        let identity = QianjiCategoryIdentity(bookID: bookID, categoryID: parentID)
        return Self.sorted(childrenByParent[identity] ?? [], bookPositions: bookPositions)
    }

    public func record(bookID: String, categoryID: String) -> QianjiCategoryRecord? {
        categoriesByIdentity[QianjiCategoryIdentity(bookID: bookID, categoryID: categoryID)]
    }

    private static func sorted(
        _ categories: [QianjiCategoryRecord],
        bookPositions: [String: Int]
    ) -> [QianjiCategoryRecord] {
        categories.sorted {
            let lhsBook = bookPositions[$0.bookId] ?? Int.max
            let rhsBook = bookPositions[$1.bookId] ?? Int.max
            if lhsBook != rhsBook { return lhsBook < rhsBook }
            if $0.sourceOrder != $1.sourceOrder { return $0.sourceOrder < $1.sourceOrder }
            return $0.id < $1.id
        }
    }
}

enum QianjiCategoryHistoryUsage {
    static func categoryID(from rawJSON: String) -> String? {
        guard let data = rawJSON.data(using: .utf8),
              let bill = try? JSONDecoder().decode(RawBill.self, from: data) else { return nil }
        return bill.categoryID?.stringValue
    }

    private struct RawBill: Decodable {
        let categoryID: ExactID?

        enum CodingKeys: String, CodingKey {
            case categoryID = "cateid"
        }
    }

    private enum ExactID: Decodable {
        case string(String)
        case integer(Int64)

        var stringValue: String {
            switch self {
            case .string(let value): return value
            case .integer(let value): return String(value)
            }
        }

        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let string = try? value.decode(String.self) {
                self = .string(string)
            } else {
                self = .integer(try value.decode(Int64.self))
            }
        }
    }
}

enum QianjiCategoryUsageOrdering {
    static func aggregate(
        categories: [QianjiCategoryRecord],
        directCounts: [QianjiCategoryIdentity: Int]
    ) -> [QianjiCategoryIdentity: Int] {
        let byIdentity = Dictionary(uniqueKeysWithValues: categories.map {
            (QianjiCategoryIdentity(bookID: $0.bookId, categoryID: $0.id), $0)
        })
        var totals = directCounts
        for category in categories {
            let identity = QianjiCategoryIdentity(bookID: category.bookId, categoryID: category.id)
            let direct = directCounts[identity, default: 0]
            guard direct > 0 else { continue }
            var parentID = category.parentId
            var depth = 0
            while let id = parentID, depth < QianjiCategorySnapshot.maximumHierarchyDepth {
                let parentIdentity = QianjiCategoryIdentity(bookID: category.bookId, categoryID: id)
                totals[parentIdentity, default: 0] += direct
                parentID = byIdentity[parentIdentity]?.parentId
                depth += 1
            }
        }
        return totals
    }

    static func ordered(
        _ records: [QianjiCategoryRecord],
        usageCounts: [QianjiCategoryIdentity: Int],
        onlyUsed: Bool
    ) -> [QianjiCategoryRecord] {
        records
            .filter {
                !onlyUsed
                    || usageCounts[QianjiCategoryIdentity(bookID: $0.bookId, categoryID: $0.id), default: 0] > 0
                    || $0.isAlwaysAvailable
            }
            .sorted {
                let lhs = usageCounts[QianjiCategoryIdentity(bookID: $0.bookId, categoryID: $0.id), default: 0]
                let rhs = usageCounts[QianjiCategoryIdentity(bookID: $1.bookId, categoryID: $1.id), default: 0]
                if lhs != rhs { return lhs > rhs }
                if $0.sourceOrder != $1.sourceOrder { return $0.sourceOrder < $1.sourceOrder }
                return $0.id < $1.id
            }
    }
}

enum QianjiReceiptCategorySelection {
    static func select(
        from categories: [QianjiCategoryRecord],
        bookID: String,
        categoryID: String?,
        income: Bool
    ) -> QianjiCategoryRecord? {
        let expectedType = income ? 1 : 0
        let matchingType = categories.filter { $0.bookId == bookID && $0.type == expectedType }
        if let categoryID, let exact = matchingType.first(where: { $0.id == categoryID }),
           exact.fixedExpenseName == nil {
            return exact
        }
        return matchingType.first(where: { $0.isCatchAll })
    }
}

public enum QianjiCategoryCatalogError: Error, LocalizedError, Equatable {
    case unsupportedSchema(Int)
    case incompleteSnapshot
    case emptyBookField
    case emptyCategoryField(String)
    case emptyParentID(String)
    case duplicateBookID(String)
    case duplicateCategoryID(String, String)
    case unknownBook(String)
    case unknownCategoryType(String, Int?)
    case orphanCategory(String, String, String)
    case categoryCycle(String, String)
    case hierarchyTooDeep(String, String, Int)
    case corruptCache(String)
    case invalidBookSelection(String)
    case pendingContextChanges
    case nestedContextUnsupported
    case duplicateLocalCategoryID(UUID)
    case mappedCategoryTypeChanged(String)
    case categoryNotInCurrentSnapshot(String)
    case categoryNotInSelectedBook(String)
    case categoryMappingMissing(String)
    case mappedCategoryNotFound(UUID)
    case mappedCategoryTypeMismatch(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchema(let version):
            return "钱迹分类目录版本 \(version) 不受支持。"
        case .incompleteSnapshot:
            return "钱迹返回的分类目录不完整，已保留上次目录。"
        case .emptyBookField:
            return "钱迹分类目录中有空的账本 ID 或名称。"
        case .emptyCategoryField(let id):
            return "钱迹分类 \(id) 的 ID、账本 ID 或名称为空。"
        case .emptyParentID(let id):
            return "钱迹分类 \(id) 的上级分类 ID 为空。"
        case .duplicateBookID(let id):
            return "钱迹分类目录中账本 ID \(id) 重复。"
        case .duplicateCategoryID(let bookID, let id):
            return "账本 \(bookID) 中分类 ID \(id) 重复。"
        case .unknownBook(let id):
            return "分类引用了不存在的账本 \(id)。"
        case .unknownCategoryType(let id, let type):
            let renderedType = type.map { String($0) } ?? "空"
            return "分类 \(id) 的收支类型 \(renderedType) 无法识别。"
        case .orphanCategory(let bookID, let id, let parentID):
            return "账本 \(bookID) 中分类 \(id) 引用了不存在的上级分类 \(parentID)。"
        case .categoryCycle(let bookID, let id):
            return "账本 \(bookID) 中分类 \(id) 存在循环层级。"
        case .hierarchyTooDeep(let bookID, let id, let limit):
            return "账本 \(bookID) 中分类 \(id) 超过 \(limit) 层。"
        case .corruptCache(let reason):
            return "本地钱迹分类缓存无效：\(reason)"
        case .invalidBookSelection(let id):
            return "账本 \(id) 不在当前分类目录中。"
        case .pendingContextChanges:
            return "本地分类数据正在修改，请保存或取消当前修改后再同步钱迹目录。"
        case .nestedContextUnsupported:
            return "钱迹分类目录需要从主 Core Data 上下文更新。"
        case .duplicateLocalCategoryID(let id):
            return "本地分类 ID \(id.uuidString) 重复，已停止同步以保护账单关联。"
        case .mappedCategoryTypeChanged(let name):
            return "钱迹分类“\(name)”的收支类型已变化；为保护历史账单，请先手动处理本地分类。"
        case .categoryNotInCurrentSnapshot(let name):
            return "分类“\(name)”已不在当前钱迹目录中。"
        case .categoryNotInSelectedBook(let name):
            return "分类“\(name)”不属于当前选中的钱迹账本。"
        case .categoryMappingMissing(let name):
            return "分类“\(name)”还没有对应的本地分类，请先同步目录。"
        case .mappedCategoryNotFound(let id):
            return "本地分类 \(id.uuidString) 不存在，请重新同步钱迹目录。"
        case .mappedCategoryTypeMismatch(let name):
            return "本地分类“\(name)”的收支类型与钱迹不一致，请重新同步目录。"
        }
    }
}

public struct QianjiCategoryMapping: Codable, Equatable {
    public let identity: QianjiCategoryIdentity
    public let localCategoryID: UUID

    public init(identity: QianjiCategoryIdentity, localCategoryID: UUID) {
        self.identity = identity
        self.localCategoryID = localCategoryID
    }
}

@MainActor
public final class QianjiCategoryCatalog: ObservableObject {
    public static let shared = QianjiCategoryCatalog()

    @Published public private(set) var books: [QianjiBookRecord] = []
    @Published public private(set) var categories: [QianjiCategoryRecord] = []
    @Published public private(set) var selectedBookID: String?
    @Published public private(set) var isLoaded = false
    @Published public private(set) var errorMessage: String?

    public var selectedBookName: String? {
        books.first(where: { $0.id == selectedBookID })?.name
    }

    private static let cacheKey = "qianji.categoryCatalog.cache.v1"
    private let defaults: UserDefaults
    private var snapshot: QianjiCategorySnapshot?
    private var index: QianjiCategoryIndex?
    private var mappingByIdentity: [QianjiCategoryIdentity: UUID] = [:]
    private var initialReuseBookID: String?
    private var usageCountByIdentity: [QianjiCategoryIdentity: Int] = [:]
    private var usageFilteringEnabled = false
    private var countedHistoryRecords: Int?

    private struct CachedCategoryUse: Codable {
        let bookID: String
        let categoryID: String
        let count: Int
    }

    private struct CachePayload: Codable {
        let version: Int
        let snapshot: QianjiCategorySnapshot
        let selectedBookID: String?
        let mappings: [QianjiCategoryMapping]
        let initialReuseBookID: String?
        let usageCounts: [CachedCategoryUse]?
        let usageFilteringEnabled: Bool?
        let countedHistoryRecords: Int?
    }

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        guard let data = defaults.data(forKey: Self.cacheKey) else { return }

        do {
            let payload = try JSONDecoder().decode(CachePayload.self, from: data)
            guard payload.version == 1 else {
                throw QianjiCategoryCatalogError.corruptCache("缓存版本 \(payload.version) 不受支持。")
            }
            let restoredIndex = try payload.snapshot.validatedIndex()
            guard payload.selectedBookID == nil
                    || payload.snapshot.books.contains(where: { $0.id == payload.selectedBookID }) else {
                throw QianjiCategoryCatalogError.corruptCache("所选账本已不存在。")
            }

            var restoredMappings: [QianjiCategoryIdentity: UUID] = [:]
            var mappedLocalIDs = Set<UUID>()
            for mapping in payload.mappings {
                guard !mapping.identity.bookID.isEmpty, !mapping.identity.categoryID.isEmpty else {
                    throw QianjiCategoryCatalogError.corruptCache("分类映射中有空 ID。")
                }
                guard restoredMappings[mapping.identity] == nil else {
                    throw QianjiCategoryCatalogError.corruptCache("分类映射重复。")
                }
                guard mappedLocalIDs.insert(mapping.localCategoryID).inserted else {
                    throw QianjiCategoryCatalogError.corruptCache("多个钱迹分类指向同一本地分类。")
                }
                restoredMappings[mapping.identity] = mapping.localCategoryID
            }

            snapshot = payload.snapshot
            index = restoredIndex
            mappingByIdentity = restoredMappings
            usageFilteringEnabled = payload.usageFilteringEnabled ?? false
            countedHistoryRecords = payload.countedHistoryRecords
            usageCountByIdentity = Dictionary(uniqueKeysWithValues: (payload.usageCounts ?? []).map {
                (QianjiCategoryIdentity(bookID: $0.bookID, categoryID: $0.categoryID), $0.count)
            })
            selectedBookID = payload.selectedBookID
            initialReuseBookID = payload.initialReuseBookID
            books = payload.snapshot.books
            updateVisibleCategories()
            isLoaded = true
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func roots(income: Bool) -> [QianjiCategoryRecord] {
        guard let index, let selectedBookID else { return [] }
        return orderedVisible(index.roots(bookID: selectedBookID, income: income))
    }

    public func children(of category: QianjiCategoryRecord) -> [QianjiCategoryRecord] {
        guard category.bookId == selectedBookID, let index else { return [] }
        return orderedVisible(index.children(of: category).filter { $0.income == category.income })
    }

    public func children(of categoryID: String) -> [QianjiCategoryRecord] {
        guard let selectedBookID, let parent = index?.record(bookID: selectedBookID, categoryID: categoryID) else {
            return []
        }
        return index.map { orderedVisible($0.children(of: parent)) } ?? []
    }

    public func record(bookID: String, categoryID: String) -> QianjiCategoryRecord? {
        index?.record(bookID: bookID, categoryID: categoryID)
    }

    @discardableResult
    public func selectBook(id: String?) -> Bool {
        guard let id else {
            selectedBookID = nil
            categories = []
            persistSelection()
            return true
        }
        guard let index, index.snapshot.books.contains(where: { $0.id == id }) else {
            errorMessage = QianjiCategoryCatalogError.invalidBookSelection(id).localizedDescription
            return false
        }
        selectedBookID = id
        updateVisibleCategories()
        errorMessage = nil
        persistSelection()
        return true
    }

    private func persistSelection() {
        guard snapshot != nil else { return }
        do {
            let payload = CachePayload(
                version: 1,
                snapshot: snapshotForCache(),
                selectedBookID: selectedBookID,
                mappings: Self.sortedMappings(mappingByIdentity),
                initialReuseBookID: initialReuseBookID,
                usageCounts: usageCountByIdentity.map {
                    CachedCategoryUse(bookID: $0.key.bookID, categoryID: $0.key.categoryID, count: $0.value)
                },
                usageFilteringEnabled: usageFilteringEnabled,
                countedHistoryRecords: countedHistoryRecords
            )
            defaults.set(try Self.makeEncoder().encode(payload), forKey: Self.cacheKey)
        } catch {
            errorMessage = "无法保存账本选择：\(error.localizedDescription)"
        }
    }

    private static func sortedMappings(
        _ mappings: [QianjiCategoryIdentity: UUID]
    ) -> [QianjiCategoryMapping] {
        mappings.map { QianjiCategoryMapping(identity: $0.key, localCategoryID: $0.value) }
            .sorted {
                if $0.identity.bookID != $1.identity.bookID {
                    return $0.identity.bookID < $1.identity.bookID
                }
                return $0.identity.categoryID < $1.identity.categoryID
            }
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private func orderedVisible(_ records: [QianjiCategoryRecord]) -> [QianjiCategoryRecord] {
        QianjiCategoryUsageOrdering.ordered(records, usageCounts: usageCountByIdentity, onlyUsed: usageFilteringEnabled)
    }

    private func updateVisibleCategories() {
        guard let index, let selectedBookID else {
            categories = []
            return
        }
        categories = orderedVisible(index.allCategories.filter { $0.bookId == selectedBookID })
    }

    private func snapshotForCache(_ source: QianjiCategorySnapshot? = nil) -> QianjiCategorySnapshot {
        guard let snapshot = source ?? snapshot else {
            return QianjiCategorySnapshot(complete: true, books: [], categories: [])
        }
        guard usageFilteringEnabled else { return snapshot }
        // Keep fixed categories' ancestors so an unused fixed child can survive a cache reload.
        let retained = Dictionary(uniqueKeysWithValues: snapshot.categories.compactMap { record in
            record.isAlwaysAvailable ? (QianjiCategoryIdentity(bookID: record.bookId, categoryID: record.id), 1) : nil
        })
        let retainedWithAncestors = QianjiCategoryUsageOrdering.aggregate(
            categories: snapshot.categories,
            directCounts: retained
        )
        let visible = snapshot.categories.filter {
            let identity = QianjiCategoryIdentity(bookID: $0.bookId, categoryID: $0.id)
            return usageCountByIdentity[identity, default: 0] > 0 || retainedWithAncestors[identity, default: 0] > 0
        }
        return QianjiCategorySnapshot(
            schemaVersion: snapshot.schemaVersion,
            complete: snapshot.complete,
            syncedAt: snapshot.syncedAt,
            books: snapshot.books,
            categories: visible
        )
    }
}

#if !CATALOG_MODEL_ONLY && canImport(CoreData)
import CoreData

@MainActor
public extension QianjiCategoryCatalog {
    func refreshUsageIfNeeded(context: NSManagedObjectContext) {
        guard countedHistoryRecords == nil else { return }
        refreshUsage(context: context)
    }

    /// Count only imported Qianji source records, one use per categorized record.
    @discardableResult
    func refreshUsage(context: NSManagedObjectContext) -> Bool {
        guard context.parent == nil, context.persistentStoreCoordinator != nil else {
            errorMessage = "无法安全读取本机分类使用记录。"
            return false
        }
        guard !context.hasChanges else {
            errorMessage = "本机账单正在修改，稍后再更新分类顺序。"
            return false
        }
        guard let index else { return false }

        do {
            let metadataRequest = NSFetchRequest<NSManagedObject>(entityName: "QianjiImportMetadata")
            metadataRequest.sortDescriptors = [NSSortDescriptor(key: "generatedAt", ascending: false)]
            metadataRequest.fetchLimit = 1
            let metadata = try context.fetch(metadataRequest).first
            let namespace = metadata?.value(forKey: "sourceNamespace") as? String
            let expectedSourceCount = (metadata?.value(forKey: "recordCount") as? NSNumber)?.intValue ?? 0

            guard let namespace, expectedSourceCount > 0 else { return false }
            let sourceRequest = NSFetchRequest<NSDictionary>(entityName: "QianjiSourceRecord")
            sourceRequest.resultType = .dictionaryResultType
            sourceRequest.propertiesToFetch = ["bookID", "rawJSON"]
            sourceRequest.predicate = NSPredicate(format: "sourceNamespace == %@", namespace)
            let sourceRecords = try context.fetch(sourceRequest)
            guard sourceRecords.count == expectedSourceCount else { return false }

            var directCounts: [QianjiCategoryIdentity: Int] = [:]
            for source in sourceRecords {
                guard let bookID = source["bookID"] as? String,
                      let rawJSON = source["rawJSON"] as? String,
                      let categoryID = QianjiCategoryHistoryUsage.categoryID(from: rawJSON),
                      index.record(bookID: bookID, categoryID: categoryID) != nil else { continue }
                let identity = QianjiCategoryIdentity(bookID: bookID, categoryID: categoryID)
                directCounts[identity, default: 0] += 1
            }

            let totals = QianjiCategoryUsageOrdering.aggregate(
                categories: index.allCategories,
                directCounts: directCounts
            )

            // Prune unused rows only after verifying a complete source snapshot. Any link protects
            // the row because Category has cascade relationships in the app's Core Data model.
            var deletedLocalIDs = Set<UUID>()
            let categoryRequest = NSFetchRequest<NSManagedObject>(entityName: "Category")
            categoryRequest.sortDescriptors = []
            let localCategories = try context.fetch(categoryRequest)
            let protectedLocalIDs = Set<UUID>(mappingByIdentity.compactMap { identity, localID -> UUID? in
                guard let record = index.record(bookID: identity.bookID, categoryID: identity.categoryID) else {
                    return nil
                }
                return totals[identity, default: 0] > 0 || record.isAlwaysAvailable ? localID : nil
            })
            for object in localCategories {
                if let localID = object.value(forKey: "id") as? UUID,
                   protectedLocalIDs.contains(localID) { continue }
                if (object.value(forKey: "income") as? Bool) == false,
                   let name = object.value(forKey: "name") as? String,
                   QianjiFixedExpense.contains(name) { continue }
                guard !Self.categoryHasRelatedData(object) else { continue }
                context.delete(object)
                if let localID = object.value(forKey: "id") as? UUID {
                    deletedLocalIDs.insert(localID)
                }
            }

            if context.hasChanges {
                do { try context.save() }
                catch {
                    context.rollback()
                    throw error
                }
            }

            mappingByIdentity = mappingByIdentity.filter { !deletedLocalIDs.contains($0.value) }
            usageCountByIdentity = totals
            usageFilteringEnabled = true
            countedHistoryRecords = expectedSourceCount
            updateVisibleCategories()
            persistSelection()
            errorMessage = nil
            return true
        } catch {
            errorMessage = "读取分类使用记录失败：\(error.localizedDescription)"
            return false
        }
    }

    func apply(
        snapshot incoming: QianjiCategorySnapshot,
        context: NSManagedObjectContext,
        refreshHistoryUsage: Bool = true
    ) throws {
        let incomingIndex = try incoming.validatedIndex()
        guard context.parent == nil else { throw QianjiCategoryCatalogError.nestedContextUnsupported }
        guard !context.hasChanges else { throw QianjiCategoryCatalogError.pendingContextChanges }

        let nextSelectedBookID: String? = {
            if let selectedBookID, incoming.books.contains(where: { $0.id == selectedBookID }) {
                return selectedBookID
            }
            return incomingIndex.preferredBookID
        }()
        let isFirstSnapshot = snapshot == nil
        let nextInitialReuseBookID = initialReuseBookID ?? (isFirstSnapshot ? incomingIndex.preferredBookID : nil)
        let mayReuseLegacyCategories = isFirstSnapshot && initialReuseBookID == nil
        var nextMappings = mappingByIdentity

        let child = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        child.parent = context
        var applyError: Error?
        var cacheData: Data?

        child.performAndWait {
            do {
                let request = NSFetchRequest<Category>(entityName: "Category")
                let localCategories = try child.fetch(request)
                var localByID: [UUID: Category] = [:]
                for local in localCategories {
                    guard let id = local.id else { continue }
                    guard localByID[id] == nil else {
                        throw QianjiCategoryCatalogError.duplicateLocalCategoryID(id)
                    }
                    localByID[id] = local
                }

                var claimedLocalIDs = Set(nextMappings.values)
                for record in incomingIndex.allCategories {
                    let identity = QianjiCategoryIdentity(bookID: record.bookId, categoryID: record.id)
                    if refreshHistoryUsage, usageFilteringEnabled,
                       usageCountByIdentity[identity, default: 0] == 0, !record.isAlwaysAvailable {
                        continue
                    }
                    guard let rawType = record.type, rawType == 0 || rawType == 1 else {
                        throw QianjiCategoryCatalogError.unknownCategoryType(record.id, record.type)
                    }
                    let income = rawType == 1
                    let target: Category

                    if let localID = nextMappings[identity] {
                        if let existing = localByID[localID] {
                            guard existing.income == income else {
                                throw QianjiCategoryCatalogError.mappedCategoryTypeChanged(record.name)
                            }
                            target = existing
                        } else {
                            let recreated = Category(context: child)
                            recreated.id = localID
                            recreated.dateCreated = Date()
                            recreated.income = income
                            localByID[localID] = recreated
                            target = recreated
                        }
                    } else {
                        var reusable: Category?
                        if nextInitialReuseBookID == record.bookId,
                           mayReuseLegacyCategories || record.fixedExpenseName != nil {
                            let candidates = localCategories.filter {
                                guard let id = $0.id else { return false }
                                return !claimedLocalIDs.contains(id)
                                    && $0.name == record.name
                                    && $0.income == income
                            }
                            if candidates.count == 1 { reusable = candidates[0] }
                        }

                        if let reusable, let localID = reusable.id {
                            target = reusable
                            nextMappings[identity] = localID
                            claimedLocalIDs.insert(localID)
                        } else {
                            var newID = UUID()
                            while localByID[newID] != nil || claimedLocalIDs.contains(newID) {
                                newID = UUID()
                            }
                            let created = Category(context: child)
                            created.id = newID
                            created.dateCreated = Date()
                            created.income = income
                            localByID[newID] = created
                            nextMappings[identity] = newID
                            claimedLocalIDs.insert(newID)
                            target = created
                        }
                    }

                    target.name = record.name
                    target.income = income
                    target.emoji = Self.emoji(for: record.name)
                    target.colour = Self.localColor(record.color)
                    target.order = Int64(record.sourceOrder)
                }

                let payload = CachePayload(
                    version: 1,
                    snapshot: refreshHistoryUsage ? snapshotForCache(incoming) : incoming,
                    selectedBookID: nextSelectedBookID,
                    mappings: Self.sortedMappings(nextMappings),
                    initialReuseBookID: nextInitialReuseBookID,
                    usageCounts: usageCountByIdentity.map {
                        CachedCategoryUse(bookID: $0.key.bookID, categoryID: $0.key.categoryID, count: $0.value)
                    },
                    usageFilteringEnabled: usageFilteringEnabled,
                    countedHistoryRecords: countedHistoryRecords
                )
                cacheData = try Self.makeEncoder().encode(payload)
                try child.save()
            } catch {
                child.rollback()
                applyError = error
            }
        }

        if let applyError { throw applyError }

        context.performAndWait {
            do {
                try context.save()
            } catch {
                context.rollback()
                applyError = error
            }
        }
        if let applyError { throw applyError }
        guard let cacheData else {
            throw QianjiCategoryCatalogError.corruptCache("同步缓存无法编码。")
        }

        defaults.set(cacheData, forKey: Self.cacheKey)
        snapshot = incoming
        index = incomingIndex
        mappingByIdentity = nextMappings
        initialReuseBookID = nextInitialReuseBookID
        selectedBookID = nextSelectedBookID
        books = incoming.books
        updateVisibleCategories()
        isLoaded = true
        errorMessage = nil
        if refreshHistoryUsage { _ = refreshUsage(context: context) }
    }

    func managedCategory(
        for record: QianjiCategoryRecord,
        context: NSManagedObjectContext
    ) throws -> Category {
        let identity = QianjiCategoryIdentity(bookID: record.bookId, categoryID: record.id)
        guard let currentRecord = index?.record(bookID: record.bookId, categoryID: record.id),
              currentRecord.type == record.type else {
            throw QianjiCategoryCatalogError.categoryNotInCurrentSnapshot(record.name)
        }
        guard selectedBookID == record.bookId else {
            throw QianjiCategoryCatalogError.categoryNotInSelectedBook(record.name)
        }
        guard let rawType = record.type, rawType == 0 || rawType == 1 else {
            throw QianjiCategoryCatalogError.unknownCategoryType(record.id, record.type)
        }
        guard let localID = mappingByIdentity[identity] else {
            throw QianjiCategoryCatalogError.categoryMappingMissing(record.name)
        }

        let request = NSFetchRequest<Category>(entityName: "Category")
        request.fetchLimit = 1
        request.predicate = NSPredicate(format: "id == %@", localID as CVarArg)
        do {
            guard let category = try context.fetch(request).first else {
                throw QianjiCategoryCatalogError.mappedCategoryNotFound(localID)
            }
            guard category.income == (rawType == 1) else {
                throw QianjiCategoryCatalogError.mappedCategoryTypeMismatch(record.name)
            }
            return category
        } catch let error as QianjiCategoryCatalogError {
            throw error
        } catch {
            throw error
        }
    }

    func record(for managedCategory: Category) -> QianjiCategoryRecord? {
        guard let localID = managedCategory.id, let index else { return nil }
        guard let (identity, _) = mappingByIdentity.first(where: { $0.value == localID }) else { return nil }
        return index.record(bookID: identity.bookID, categoryID: identity.categoryID)
    }

    func managedFixedExpenseCategory(named name: String, context: NSManagedObjectContext) throws -> Category {
        guard let canonical = QianjiFixedExpense.categoryName(for: name) else {
            throw QianjiCategoryCatalogError.categoryNotInCurrentSnapshot(name)
        }
        let matches = categories.filter { $0.fixedExpenseName == canonical }
        if let record = matches.first(where: { $0.name == canonical }) ?? matches.first {
            do {
                let existing = try managedCategory(for: record, context: context)
                if QianjiFixedExpense.categoryName(for: existing.name ?? "") == canonical {
                    return existing
                }
            } catch QianjiCategoryCatalogError.categoryMappingMissing, QianjiCategoryCatalogError.mappedCategoryNotFound {
                // The on-device category may have been pruned or deleted before this group existed.
            }
        }
        return try managedLocalExpenseCategory(named: canonical, context: context) {
            QianjiFixedExpense.categoryName(for: $0) == canonical
        }
    }

    func managedOtherExpenseCategory(context: NSManagedObjectContext) throws -> Category {
        if let record = categories.first(where: { $0.income == false && $0.isCatchAll }) {
            let category = try managedCategory(for: record, context: context)
            if category.name == "其他" || category.name == "其它" { return category }
        }
        return try managedLocalExpenseCategory(named: "其他", context: context) {
            $0 == "其他" || $0 == "其它"
        }
    }

    private func managedLocalExpenseCategory(
        named name: String,
        context: NSManagedObjectContext,
        matchesName: (String) -> Bool
    ) throws -> Category {
        let mappedIDs = Set(mappingByIdentity.values)
        let request = NSFetchRequest<Category>(entityName: "Category")
        request.predicate = NSPredicate(format: "income == NO")
        request.sortDescriptors = [NSSortDescriptor(key: "dateCreated", ascending: true)]
        let matches = try context.fetch(request).filter { category in
            if let id = category.id, mappedIDs.contains(id) { return false }
            return matchesName(category.name ?? "")
        }
        if let existing = matches.first(where: { $0.name == name }) ?? matches.first {
            return existing
        }

        let category = Category(context: context)
        category.id = UUID()
        category.name = name
        category.income = false
        category.dateCreated = Date()
        category.emoji = Self.emoji(for: name)
        category.colour = Self.localColor(nil)
        return category
    }

    static func categoryHasRelatedData(_ category: NSManagedObject) -> Bool {
        for relationship in category.entity.relationshipsByName.values {
            guard let value = category.value(forKey: relationship.name) else { continue }
            if relationship.isToMany {
                if let set = value as? NSSet, set.count == 0 { continue }
                if let orderedSet = value as? NSOrderedSet, orderedSet.count == 0 { continue }
                if let array = value as? [Any], array.isEmpty { continue }
                return true
            }
            return true
        }
        return false
    }

    private static func emoji(for categoryName: String) -> String {
        let name = categoryName.lowercased()
        let mappings: [(keywords: [String], emoji: String)] = [
            (["餐", "吃", "食", "food", "meal", "dining"], "🍽️"),
            (["房", "住", "租", "housing", "rent"], "🏠"),
            (["水电", "电费", "燃气", "水费", "utilities", "bill"], "💡"),
            (["交通", "公交", "地铁", "打车", "travel", "transport"], "🚗"),
            (["医疗", "医院", "药", "health", "medical"], "🩺"),
            (["购物", "日用", "百货", "shopping"], "🛍️"),
            (["娱乐", "游戏", "电影", "entertainment"], "🎮"),
            (["学习", "教育", "书", "education", "study"], "📚"),
            (["工资", "薪", "收入", "salary", "income"], "💰"),
            (["宠物", "pet"], "🐾"),
            (["通讯", "话费", "网费", "phone", "internet"], "📱"),
            (["社保", "保险", "insurance"], "🛡️")
        ]
        return mappings.first(where: { mapping in
            mapping.keywords.contains(where: { name.contains($0) })
        })?.emoji ?? "📦"
    }

    private static func localColor(_ candidate: String?) -> String {
        guard let candidate else { return "#808080" }
        let value = candidate.hasPrefix("#") ? String(candidate.dropFirst()) : candidate
        let hexDigits = CharacterSet(charactersIn: "0123456789abcdefABCDEF")
        guard (value.count == 6 || value.count == 8),
              value.unicodeScalars.allSatisfy({ hexDigits.contains($0) }) else {
            return "#808080"
        }
        return "#" + value.uppercased()
    }
}
#endif
