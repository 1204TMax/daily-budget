import CoreData
import Foundation
import SwiftUI

/// A read-only window into the imported Qianji archive. These rows do not
/// directly edit the source; supported daily entries are also projected into the local ledger.
struct QianjiHistoryView: View {
    @Environment(\.managedObjectContext) private var context

    @State private var books: [QianjiHistoryBook] = []
    @State private var assets: [QianjiAssetSnapshot] = []
    @State private var importDate: Date?
    @State private var importedRecordCount: Int64?
    @State private var budgetsAllHistory: Bool?

    @State private var selectedBookID: String?
    @State private var selectedType: QianjiHistoryTypeFilter = .all
    @State private var searchText = ""
    @State private var records: [QianjiHistoryRecord] = []
    @State private var matchingRecordCount: Int?
    @State private var nextOffset = 0
    @State private var hasMoreRecords = true
    @State private var isLoading = false
    @State private var didLoad = false
    @State private var loadMessage: String?
    @State private var selectedRecord: QianjiHistoryRecord?
    @State private var isShowingAssets = false

    private let pageSize = 80

    private var bookNamesByID: [String: String] {
        var result: [String: String] = [:]
        for book in books { result[book.id] = book.name }
        return result
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                titleBlock
                importSummary
                searchField
                bookPicker
                typeFilterPicker

                HStack {
                    Text(resultSummary)
                        .font(.footnote.weight(.medium))
                        .foregroundColor(Color.SubtitleText)
                    Spacer()
                    if isLoading && records.isEmpty {
                        ProgressView()
                            .scaleEffect(0.85)
                    }
                }

                if let loadMessage {
                    ContentUnavailableViewCompat(
                        title: "暂时无法读取钱迹历史",
                        message: loadMessage,
                        systemImage: "exclamationmark.triangle"
                    )
                } else if records.isEmpty && !isLoading {
                    ContentUnavailableViewCompat(
                        title: searchText.isEmpty ? "还没有钱迹历史" : "没有找到相关记录",
                        message: searchText.isEmpty
                            ? "导入后，钱迹原始账单会显示在这里。"
                            : "试试其他备注或分类名称。",
                        systemImage: "doc.text.magnifyingglass"
                    )
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(records) { record in
                            Button {
                                selectedRecord = record
                            } label: {
                                QianjiHistoryRow(
                                    record: record,
                                    bookName: bookName(for: record.bookID)
                                )
                            }
                            .buttonStyle(.plain)
                            Divider()
                                .padding(.leading, 14)
                        }

                        if hasMoreRecords {
                            Button { loadNextPage() } label: {
                                HStack(spacing: 8) {
                                    if isLoading {
                                        ProgressView()
                                            .scaleEffect(0.85)
                                    }
                                    Text(isLoading ? "正在加载" : "继续加载历史")
                                }
                                .font(.subheadline.weight(.medium))
                                .foregroundColor(Color.DarkIcon)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                            }
                            .buttonStyle(.plain)
                            .disabled(isLoading)
                            .onAppear {
                                if !isLoading { loadNextPage() }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .background(Color.SecondaryBackground, in: RoundedRectangle(cornerRadius: 18))
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 32)
        }
        .background(Color.PrimaryBackground.ignoresSafeArea())
        .refreshable {
            loadImportMetadata()
            reloadRecords()
        }
        .onAppear(perform: loadInitialData)
        .onChange(of: selectedBookID) { _ in reloadRecords() }
        .onChange(of: selectedType) { _ in reloadRecords() }
        .onChange(of: searchText) { _ in reloadRecords() }
        .sheet(item: $selectedRecord) { record in
            NavigationView {
                QianjiHistoryDetailView(
                    record: record,
                    bookName: bookName(for: record.bookID)
                )
            }
        }
        .sheet(isPresented: $isShowingAssets) {
            NavigationView {
                QianjiAssetSnapshotView(assets: assets)
            }
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("钱迹历史")
                .font(.system(size: 28, weight: .semibold, design: .rounded))
                .foregroundColor(Color.PrimaryText)
            Text("只读查看已导入的原始账单")
                .font(.subheadline)
                .foregroundColor(Color.SubtitleText)
        }
        .accessibilityElement(children: .combine)
    }

    private var importSummary: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(importedRecordCount.map(Self.countText) ?? "—")
                        .font(.system(size: 27, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(Color.PrimaryText)
                    Text("条已导入")
                        .font(.footnote)
                        .foregroundColor(Color.SubtitleText)
                }

                Spacer(minLength: 12)

                VStack(alignment: .trailing, spacing: 4) {
                    Text("导入时间")
                        .font(.caption)
                        .foregroundColor(Color.SubtitleText)
                    Text(importDate.map(Self.importDateText) ?? "暂无记录")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(Color.PrimaryText)
                        .multilineTextAlignment(.trailing)
                }
            }

            Button {
                isShowingAssets = true
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "building.columns")
                    Text("查看账户快照")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Color.SubtitleText)
                }
                .font(.subheadline.weight(.medium))
                .foregroundColor(Color.PrimaryText)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if budgetsAllHistory == false {
                Text("钱迹预算设置未迁移；本机每日预算设置已保留。")
                    .font(.footnote)
                    .foregroundColor(Color.SubtitleText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.SecondaryBackground, in: RoundedRectangle(cornerRadius: 20))
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(Color.SubtitleText)
            TextField("搜索备注或分类", text: $searchText)
                .font(.subheadline)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(Color.SubtitleText.opacity(0.7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color.SecondaryBackground, in: RoundedRectangle(cornerRadius: 14))
    }

    private var bookPicker: some View {
        HStack(spacing: 10) {
            Image(systemName: "book.closed")
                .foregroundColor(Color.SubtitleText)
            Picker(selectedBookTitle, selection: $selectedBookID) {
                Text("全部账本").tag(nil as String?)
                ForEach(books) { book in
                    Text(book.name).tag(book.id as String?)
                }
            }
            .pickerStyle(.menu)
            .tint(Color.DarkIcon)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 5)
        .background(Color.SecondaryBackground, in: RoundedRectangle(cornerRadius: 14))
    }

    private var selectedBookTitle: String {
        guard let selectedBookID else { return "全部账本" }
        return books.first(where: { $0.id == selectedBookID })?.name ?? "账本 \(selectedBookID)"
    }

    private var typeFilterPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(QianjiHistoryTypeFilter.allCases) { filter in
                    Button {
                        selectedType = filter
                    } label: {
                        Text(filter.title)
                            .font(.caption.weight(.medium))
                            .foregroundColor(selectedType == filter ? .white : Color.PrimaryText)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 9)
                            .background(
                                selectedType == filter
                                    ? Color.DarkIcon
                                    : Color.SecondaryBackground,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var resultSummary: String {
        guard let matchingRecordCount else { return "按发生时间从新到旧" }
        if selectedBookID == nil && selectedType == .all && searchText.isEmpty {
            return "共 \(Self.countText(matchingRecordCount)) 条记录 · 按时间倒序"
        }
        return "找到 \(Self.countText(matchingRecordCount)) 条 · 按时间倒序"
    }

    private func loadInitialData() {
        guard !didLoad else { return }
        didLoad = true
        loadImportMetadata()
        reloadRecords()
    }

    private func loadImportMetadata() {
        do {
            let request = NSFetchRequest<NSManagedObject>(entityName: "QianjiImportMetadata")
            request.sortDescriptors = [NSSortDescriptor(key: "generatedAt", ascending: false)]
            request.fetchLimit = 1

            guard let metadata = try context.fetch(request).first else { return }
            importDate = metadata.value(forKey: "generatedAt") as? Date
            importedRecordCount = Self.int64Value(metadata.value(forKey: "recordCount"))

            guard let metadataJSON = metadata.value(forKey: "metadataJSON") as? String,
                  let data = metadataJSON.data(using: .utf8),
                  let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return
            }

            books = Self.readBooks(root["books"])
            assets = Self.readAssets(root["assets"])
            if let coverage = root["coverage"] as? [String: Any] {
                budgetsAllHistory = coverage["budgetsAllHistory"] as? Bool
            }
        } catch {
            // The bill list remains independently readable if metadata is absent or malformed.
        }
    }

    private func reloadRecords() {
        records = []
        matchingRecordCount = nil
        nextOffset = 0
        hasMoreRecords = true
        loadMessage = nil
        loadNextPage(isFirstPage: true)
    }

    private func loadNextPage(isFirstPage: Bool = false) {
        guard !isLoading, hasMoreRecords else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            let predicate = currentPredicate
            if isFirstPage {
                let countRequest = NSFetchRequest<NSFetchRequestResult>(entityName: "QianjiSourceRecord")
                countRequest.predicate = predicate
                let count = try context.count(for: countRequest)
                matchingRecordCount = count
                if importedRecordCount == nil,
                   selectedBookID == nil,
                   selectedType == .all,
                   searchText.isEmpty {
                    importedRecordCount = Int64(count)
                }
            }

            let request = NSFetchRequest<NSManagedObject>(entityName: "QianjiSourceRecord")
            request.sortDescriptors = [
                NSSortDescriptor(key: "occurredAt", ascending: false),
                NSSortDescriptor(key: "stableKey", ascending: true)
            ]
            request.predicate = predicate
            request.fetchOffset = nextOffset
            request.fetchLimit = pageSize
            request.fetchBatchSize = pageSize
            request.includesPendingChanges = true

            let page = try context.fetch(request).map { QianjiHistoryRecord(object: $0) }
            records.append(contentsOf: page)
            nextOffset += page.count
            hasMoreRecords = page.count == pageSize
        } catch {
            loadMessage = "请确认钱迹历史已导入，然后重新打开此页面。"
            hasMoreRecords = false
        }
    }

    private var currentPredicate: NSPredicate? {
        var predicates: [NSPredicate] = []

        if let selectedBookID {
            predicates.append(NSPredicate(format: "bookID == %@", selectedBookID))
        }

        if let typeCodes = selectedType.typeCodes {
            let values = typeCodes.map { NSNumber(value: $0) }
            predicates.append(NSPredicate(format: "typeCode IN %@", values as NSArray))
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            predicates.append(
                NSPredicate(
                    format: "(note CONTAINS[cd] %@) OR (categoryName CONTAINS[cd] %@)",
                    query,
                    query
                )
            )
        }

        guard !predicates.isEmpty else { return nil }
        return NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
    }

    private func bookName(for bookID: String) -> String {
        if let name = bookNamesByID[bookID], !name.isEmpty { return name }
        return bookID.isEmpty ? "未记录账本" : "账本 \(bookID)"
    }

    private static func readBooks(_ value: Any?) -> [QianjiHistoryBook] {
        guard let rows = value as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            guard let id = row["id"] as? String,
                  let name = row["name"] as? String,
                  !id.isEmpty,
                  !name.isEmpty else { return nil }
            return QianjiHistoryBook(id: id, name: name)
        }
    }

    private static func readAssets(_ value: Any?) -> [QianjiAssetSnapshot] {
        guard let rows = value as? [[String: Any]] else { return [] }
        return rows.enumerated().map { index, row in
            let rawJSON = row["rawJSON"] as? String ?? prettyJSONString(row)
            return QianjiAssetSnapshot(
                id: row["id"] as? String ?? "asset-\(index)",
                name: row["name"] as? String,
                currency: row["currency"] as? String,
                money: row["money"] as? String,
                type: int64Value(row["type"]).map { Int($0) },
                rawJSON: rawJSON
            )
        }
    }

    private static func prettyJSONString(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return "账户原始快照不可用"
        }
        return text
    }

    private static func int64Value(_ value: Any?) -> Int64? {
        guard let value else { return nil }
        if let number = value as? NSNumber { return number.int64Value }
        if let integer = value as? Int64 { return integer }
        if let integer = value as? Int { return Int64(integer) }
        return nil
    }

    private static func countText(_ count: Int64) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: count)) ?? String(count)
    }

    private static func countText(_ count: Int) -> String {
        countText(Int64(count))
    }

    private static func importDateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy年M月d日 HH:mm"
        return formatter.string(from: date)
    }
}

private struct QianjiHistoryRow: View {
    let record: QianjiHistoryRecord
    let bookName: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(record.categoryName.isEmpty ? record.typeName : record.categoryName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(record.typeName)
                    Text("·")
                    Text(bookName)
                }
                .font(.caption)
                .foregroundColor(Color.SubtitleText)
                .lineLimit(1)

                if !record.note.isEmpty {
                    Text(record.note)
                        .font(.caption)
                        .foregroundColor(Color.SubtitleText)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 5) {
                Text(record.originalAmount)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundColor(record.typeCode == 0 ? Color.AlertRed : Color.PrimaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(record.occurredAt.map(Self.dateText) ?? "时间未知")
                    .font(.caption2)
                    .foregroundColor(Color.SubtitleText)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 13)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("查看原始账单详情")
    }

    private static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: date)
    }
}

private struct QianjiHistoryDetailView: View {
    @Environment(\.dismiss) private var dismiss

    let record: QianjiHistoryRecord
    let bookName: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(record.categoryName.isEmpty ? record.typeName : record.categoryName)
                        .font(.system(size: 24, weight: .semibold, design: .rounded))
                        .foregroundColor(Color.PrimaryText)
                    Text(record.originalAmount)
                        .font(.system(size: 25, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(record.typeCode == 0 ? Color.AlertRed : Color.PrimaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
                .background(Color.SecondaryBackground, in: RoundedRectangle(cornerRadius: 18))

                VStack(spacing: 0) {
                    detailRow("发生时间", record.occurredAt.map(Self.dateText) ?? "时间未知")
                    Divider()
                    detailRow("账本", bookName)
                    Divider()
                    detailRow("类型", record.typeName)
                }
                .padding(.horizontal, 16)
                .background(Color.SecondaryBackground, in: RoundedRectangle(cornerRadius: 18))

                VStack(alignment: .leading, spacing: 9) {
                    Text("备注")
                        .font(.footnote.weight(.medium))
                        .foregroundColor(Color.SubtitleText)
                    Text(record.note.isEmpty ? "无备注" : record.note)
                        .font(.subheadline)
                        .foregroundColor(Color.PrimaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .lineSpacing(3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Color.SecondaryBackground, in: RoundedRectangle(cornerRadius: 18))

                DisclosureGroup("原始记录") {
                    Text(record.rawJSON.isEmpty ? "原始记录不可用" : record.rawJSON)
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundColor(Color.SubtitleText)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 10)
                }
                .font(.subheadline.weight(.medium))
                .foregroundColor(Color.PrimaryText)
                .padding(16)
                .background(Color.SecondaryBackground, in: RoundedRectangle(cornerRadius: 18))

                Text("这是钱迹导入历史，只读展示，不会修改钱迹或本机记账。")
                    .font(.footnote)
                    .foregroundColor(Color.SubtitleText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
        }
        .background(Color.PrimaryBackground.ignoresSafeArea())
        .navigationTitle("账单详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("完成") { dismiss() }
            }
        }
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(title)
                .foregroundColor(Color.SubtitleText)
            Spacer(minLength: 12)
            Text(value)
                .foregroundColor(Color.PrimaryText)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .font(.subheadline)
        .padding(.vertical, 14)
    }

    private static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy年M月d日 HH:mm:ss"
        return formatter.string(from: date)
    }
}

private struct QianjiAssetSnapshotView: View {
    @Environment(\.dismiss) private var dismiss

    let assets: [QianjiAssetSnapshot]

    var body: some View {
        Group {
            if assets.isEmpty {
                ContentUnavailableViewCompat(
                    title: "没有账户快照",
                    message: "本次钱迹导入没有包含账户信息。",
                    systemImage: "building.columns"
                )
            } else {
                List {
                    Section {
                        Text("以下是导入时保存的钱迹账户快照，不是银行实时余额，也不会随本机记账更新。")
                            .font(.footnote)
                            .foregroundColor(Color.SubtitleText)
                            .listRowBackground(Color.clear)
                    }

                    Section("导入时账户") {
                        ForEach(assets) { asset in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(asset.displayName)
                                    .font(.headline)
                                    .foregroundColor(Color.PrimaryText)

                                snapshotField(
                                    "来源币种",
                                    asset.displayCurrency
                                )
                                snapshotField(
                                    "导入时余额",
                                    asset.displayMoney
                                )
                                if let type = asset.type {
                                    snapshotField("账户类型编号", String(type))
                                }

                                DisclosureGroup("原始账户记录") {
                                    Text(asset.rawJSON)
                                        .font(.system(.footnote, design: .monospaced))
                                        .foregroundColor(Color.SubtitleText)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.top, 8)
                                }
                                .font(.footnote.weight(.medium))
                                .foregroundColor(Color.DarkIcon)
                            }
                            .padding(.vertical, 8)
                            .listRowBackground(Color.SecondaryBackground)
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .background(Color.PrimaryBackground)
            }
        }
        .navigationTitle("账户快照")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("完成") { dismiss() }
            }
        }
        .background(Color.PrimaryBackground.ignoresSafeArea())
    }

    private func snapshotField(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .foregroundColor(Color.SubtitleText)
            Spacer(minLength: 8)
            Text(value)
                .foregroundColor(Color.PrimaryText)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .font(.subheadline)
    }
}

private struct ContentUnavailableViewCompat: View {
    let title: String
    let message: String
    let systemImage: String

    var body: some View {
        VStack(spacing: 9) {
            Image(systemName: systemImage)
                .font(.system(size: 29, weight: .regular))
                .foregroundColor(Color.SubtitleText.opacity(0.8))
                .padding(.bottom, 3)
            Text(title)
                .font(.headline)
                .foregroundColor(Color.PrimaryText)
            Text(message)
                .font(.subheadline)
                .foregroundColor(Color.SubtitleText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 22)
        .padding(.vertical, 34)
        .background(Color.SecondaryBackground, in: RoundedRectangle(cornerRadius: 18))
    }
}

private struct QianjiHistoryRecord: Identifiable {
    let id: String
    let stableKey: String
    let sourceNamespace: String
    let sourceID: String
    let bookID: String
    let typeCode: Int64?
    let occurredAt: Date?
    let amountText: String
    let currencyCode: String
    let categoryName: String
    let note: String
    let rawJSON: String

    init(object: NSManagedObject) {
        stableKey = Self.string(object, "stableKey") ?? ""
        id = stableKey.isEmpty
            ? object.objectID.uriRepresentation().absoluteString
            : stableKey
        sourceNamespace = Self.string(object, "sourceNamespace") ?? ""
        sourceID = Self.string(object, "sourceID") ?? ""
        bookID = Self.string(object, "bookID") ?? ""
        typeCode = Self.integer(object.value(forKey: "typeCode"))
        occurredAt = object.value(forKey: "occurredAt") as? Date
        amountText = Self.string(object, "amountText") ?? "金额未提供"
        currencyCode = Self.string(object, "currencyCode") ?? ""
        categoryName = Self.string(object, "categoryName") ?? ""
        note = Self.string(object, "note") ?? ""
        rawJSON = Self.string(object, "rawJSON") ?? ""
    }

    var originalAmount: String {
        currencyCode.isEmpty ? amountText : "\(currencyCode) \(amountText)"
    }

    var typeName: String {
        guard let typeCode else { return "类型未知" }
        switch typeCode {
        case 0: return "支出"
        case 1: return "收入"
        case 2: return "转账"
        case 3: return "信用卡还款"
        case 4: return "收回借出"
        case 5: return "待报销支出"
        case 6: return "借入"
        case 7: return "借出"
        case 9: return "偿还借入"
        case 10: return "借入利息"
        case 11: return "借出利息"
        case 20: return "退款"
        case 21: return "报销入账"
        default: return "未知类型（type \(typeCode)）"
        }
    }

    private static func string(_ object: NSManagedObject, _ key: String) -> String? {
        guard let value = object.value(forKey: key) as? String else { return nil }
        return value
    }

    private static func integer(_ value: Any?) -> Int64? {
        guard let value else { return nil }
        if let number = value as? NSNumber { return number.int64Value }
        if let integer = value as? Int64 { return integer }
        if let integer = value as? Int { return Int64(integer) }
        return nil
    }
}

private enum QianjiHistoryTypeFilter: String, CaseIterable, Identifiable, Equatable {
    case all
    case expense
    case income
    case transfer
    case refund
    case reimbursement
    case loan

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .expense: return "支出"
        case .income: return "收入"
        case .transfer: return "转账"
        case .refund: return "退款"
        case .reimbursement: return "报销"
        case .loan: return "借贷"
        }
    }

    var typeCodes: [Int64]? {
        switch self {
        case .all: return nil
        case .expense: return [0]
        case .income: return [1]
        case .transfer: return [2, 3]
        case .refund: return [20]
        case .reimbursement: return [5, 21]
        case .loan: return [4, 6, 7, 9, 10, 11]
        }
    }
}

private struct QianjiHistoryBook: Identifiable, Hashable {
    let id: String
    let name: String
}

private struct QianjiAssetSnapshot: Identifiable {
    let id: String
    let name: String?
    let currency: String?
    let money: String?
    let type: Int?
    let rawJSON: String

    var displayName: String {
        guard let name, !name.isEmpty else { return "未提供账户名称" }
        return name
    }

    var displayCurrency: String {
        guard let currency, !currency.isEmpty else { return "源数据未提供" }
        return currency
    }

    var displayMoney: String {
        guard let money else { return "源数据未提供" }
        return currency.map { "\($0) \(money)" } ?? money
    }
}
