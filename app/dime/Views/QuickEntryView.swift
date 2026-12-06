import CoreData
import Foundation
import SwiftUI
import UIKit

@MainActor
struct QuickEntryView: View {
    @ObservedObject private var catalog: QianjiCategoryCatalog
    @EnvironmentObject private var dataController: DataController
    @EnvironmentObject private var hubClient: HubIncomeClient
    @Environment(\.managedObjectContext) private var context
    @Environment(\.dismiss) private var dismiss

    /// The app layer owns the authenticated sync flow and injects it here.
    var onRequestSync: (() -> Void)?

    @State private var income = false
    @State private var expenseGroup: ExpenseGroup = .living
    @State private var selectedFixedExpense: String?
    @State private var selectedCategoryID: String?
    @State private var categoryPath: [QianjiCategoryRecord] = []
    @State private var amount = QuickEntryAmountInput()
    @State private var note = ""
    @State private var date = Date.now
    @State private var isSaving = false
    @FocusState private var noteFieldFocused: Bool
    @State private var showConnection = false
    @State private var showBookPicker = false
    @State private var showDatePicker = false
    @State private var showToast = false
    @State private var showingAlert = false
    @State private var alertTitle = ""
    @State private var alertMessage = ""

    init(onRequestSync: (() -> Void)? = nil) {
        self.onRequestSync = onRequestSync
        _catalog = ObservedObject(wrappedValue: QianjiCategoryCatalog.shared)
    }

    private var tint: Color {
        Color(uiColor: income ? .systemGreen : .systemRed)
    }

    private var background: Color {
        Color(uiColor: .systemBackground)
    }

    private var secondaryBackground: Color {
        Color(uiColor: .secondarySystemBackground)
    }

    private var currentRoots: [QianjiCategoryRecord] {
        entryCategories(catalog.roots(income: income))
    }

    private var visibleCategories: [QianjiCategoryRecord] {
        guard let parent = categoryPath.last else { return currentRoots }
        return entryCategories(catalog.children(of: parent))
    }

    private func entryCategories(_ categories: [QianjiCategoryRecord]) -> [QianjiCategoryRecord] {
        guard !income else { return categories }
        return categories.flatMap { category in
            if category.fixedExpenseName != nil {
                return entryCategories(catalog.children(of: category))
            }
            return [category]
        }
    }

    private var isFixedExpense: Bool {
        !income && expenseGroup == .fixed
    }

    private var selectedCategory: QianjiCategoryRecord? {
        guard let selectedCategoryID else { return nil }
        return catalog.categories.first { $0.id == selectedCategoryID && $0.fixedExpenseName == nil }
    }

    private var rootFingerprint: String {
        currentRoots.map(\.id).joined(separator: "|")
    }

    private var categoryFingerprint: String {
        catalog.categories.map { "\($0.id):\($0.name)" }.joined(separator: "|")
    }

    private var bookTitle: String {
        guard let name = catalog.selectedBookName, !name.isEmpty else { return "选择账本" }
        return name
    }

    private var dateTitle: String {
        let calendar = beijingCalendar
        if calendar.isDate(date, inSameDayAs: Date()) { return "今天" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = calendar
        formatter.timeZone = beijingTimeZone
        formatter.dateFormat = "M月d日"
        return formatter.string(from: date)
    }

    private var beijingTimeZone: TimeZone {
        TimeZone(identifier: "Asia/Shanghai") ?? .current
    }

    private var beijingCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = beijingTimeZone
        return calendar
    }

    var body: some View {
        GeometryReader { geometry in
            let keyHeight = max(44, min(58, (geometry.size.height - 575) / 4))

            VStack(spacing: 0) {
                header
                Rectangle()
                    .fill(Color(uiColor: .separator).opacity(0.55))
                    .frame(height: 0.5)

                if !income {
                    expenseGroups
                }

                categoryGrid
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                bottomControls(keyHeight: keyHeight)
            }
            .background(background.ignoresSafeArea())
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { noteFieldFocused = false }
                }
            }
            .overlay(alignment: .top) {
                if showToast {
                    Text("已保存到本机账单")
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundColor(Color(uiColor: .label))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(secondaryBackground, in: Capsule())
                        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                        .padding(.top, 5)
                        .allowsHitTesting(false)
                }
            }
        }
        .background(background.ignoresSafeArea())
        .onAppear {
            selectDefaultCategoryIfNeeded()
        }
        .onChange(of: income) { _ in
            expenseGroup = .living
            selectedFixedExpense = nil
            categoryPath.removeAll()
            selectedCategoryID = nil
            selectDefaultCategoryIfNeeded()
        }
        .onChange(of: rootFingerprint) { _ in
            if selectedCategoryID == nil { selectDefaultCategoryIfNeeded() }
        }
        .onChange(of: categoryFingerprint) { _ in
            if selectedCategory?.income != income {
                categoryPath.removeAll()
                selectedCategoryID = nil
                selectDefaultCategoryIfNeeded()
            }
        }
        .sheet(isPresented: $showConnection, onDismiss: {
            if hubClient.isAuthenticated { startAuthenticatedCategorySync() }
        }) {
            HubConnectionView(client: hubClient)
        }
        .sheet(isPresented: $showBookPicker) {
            bookPicker
        }
        .sheet(isPresented: $showDatePicker) {
            datePickerSheet
        }
        .alert(isPresented: $showingAlert) {
            Alert(
                title: Text(alertTitle),
                message: Text(alertMessage),
                dismissButton: .default(Text("好"))
            )
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 22, weight: .regular))
                    .foregroundColor(Color(uiColor: .secondaryLabel))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回预算首页")

            typeSelector
                .frame(maxWidth: 300)

            if !catalog.isLoaded {
                Button {
                    requestCategorySync()
                } label: {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 25, weight: .regular))
                        .foregroundColor(Color(uiColor: .secondaryLabel))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("同步钱迹分类")
            } else {
                Color.clear.frame(width: 44, height: 44)
            }
        }
        .padding(.horizontal, 13)
        .frame(height: 56)
    }

    private var typeSelector: some View {
        HStack(spacing: 2) {
            modeButton(title: "支出", mode: .expense)
            modeButton(title: "收入", mode: .income)
            modeButton(title: "转账", mode: .transfer)
        }
        .padding(3)
        .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
        .accessibilityElement(children: .contain)
    }

    private func modeButton(title: String, mode: EntryMode) -> some View {
        let isSelected = (mode == .expense && !income) || (mode == .income && income)

        return Button {
            switch mode {
            case .expense:
                if income { income = false }
            case .income:
                if !income { income = true }
            case .transfer:
                presentAlert(
                    title: "暂不支持转账",
                    message: "当前版本只记录支出和收入，转账功能尚未接入。"
                )
            }
        } label: {
            Text(title)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundColor(isSelected ? tint : Color(uiColor: .secondaryLabel))
                .frame(maxWidth: .infinity, minHeight: 40)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(background)
                            .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var expenseGroups: some View {
        HStack(spacing: 4) {
            expenseGroupButton("生活", group: .living)
            expenseGroupButton("固定开销", group: .fixed)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .accessibilityElement(children: .contain)
    }

    private func expenseGroupButton(_ title: String, group: ExpenseGroup) -> some View {
        let isSelected = expenseGroup == group
        return Button {
            guard expenseGroup != group else { return }
            expenseGroup = group
            selectedFixedExpense = nil
        } label: {
            Text(title)
                .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                .foregroundColor(isSelected ? tint : Color(uiColor: .secondaryLabel))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background {
                    if isSelected {
                        Capsule().fill(tint.opacity(0.1))
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var categoryGrid: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 6) {
                if !isFixedExpense && (hubClient.categorySyncError != nil
                    || (hubClient.isSyncingCategories && !visibleCategories.isEmpty)) {
                    categorySyncStatus
                }

                if !isFixedExpense, let parent = categoryPath.last {
                    Button {
                        categoryPath.removeLast()
                        selectedCategoryID = parent.id
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 12, weight: .semibold))
                            Text(parent.name)
                                .font(.system(size: 14, weight: .medium, design: .rounded))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .foregroundColor(Color(uiColor: .secondaryLabel))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回\(parent.name)的下级分类")
                    .padding(.horizontal, 12)
                }

                if !isFixedExpense && visibleCategories.isEmpty {
                    emptyCategories
                } else {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 2), count: 5),
                        spacing: 8
                    ) {
                        if isFixedExpense {
                            ForEach(QianjiFixedExpense.categoryNames, id: \.self) { name in
                                categoryCell(name: name, isSelected: selectedFixedExpense == name) {
                                    selectedFixedExpense = name
                                }
                            }
                        } else {
                            ForEach(visibleCategories, id: \.id) { category in
                                categoryCell(category)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
            }
        }
    }

    @ViewBuilder
    private var emptyCategories: some View {
        VStack(spacing: 9) {
            if hubClient.isSyncingCategories {
                ProgressView()
                Text("正在加载钱迹分类…")
                    .font(.system(size: 14, design: .rounded))
                    .foregroundColor(Color(uiColor: .secondaryLabel))
            } else if !catalog.isLoaded && !hubClient.isAuthenticated {
                Image(systemName: "link")
                    .font(.system(size: 22))
                    .foregroundColor(Color(uiColor: .tertiaryLabel))
                Text("先连接工作台，自动同步钱迹分类")
                    .font(.system(size: 14, design: .rounded))
                    .foregroundColor(Color(uiColor: .secondaryLabel))
                    .multilineTextAlignment(.center)
                Button("连接工作台并同步分类") { requestCategorySync() }
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundColor(tint)
                    .frame(minHeight: 44)
            } else {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 22))
                    .foregroundColor(Color(uiColor: .tertiaryLabel))
                Text(catalog.errorMessage ?? (catalog.books.isEmpty ? "尚未同步分类" : "当前账本没有此类分类"))
                    .font(.system(size: 14, design: .rounded))
                    .foregroundColor(Color(uiColor: .secondaryLabel))
                    .multilineTextAlignment(.center)
                if !catalog.isLoaded {
                    Button("同步钱迹分类") { requestCategorySync() }
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundColor(tint)
                        .frame(minHeight: 44)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 128)
        .padding(.horizontal, 24)
    }

    private var categorySyncStatus: some View {
        HStack(alignment: .center, spacing: 8) {
            if hubClient.isSyncingCategories {
                ProgressView()
                    .controlSize(.small)
                Text("正在同步钱迹分类…")
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundColor(Color(uiColor: .secondaryLabel))
            } else if let error = hubClient.categorySyncError {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundColor(Color(uiColor: .systemRed))
                Text(error)
                    .font(.system(size: 13, design: .rounded))
                    .foregroundColor(Color(uiColor: .secondaryLabel))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("重试") { requestCategorySync() }
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .frame(minWidth: 44, minHeight: 44)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .background(
            hubClient.categorySyncError == nil
                ? secondaryBackground
                : Color(uiColor: .systemRed).opacity(0.08),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .padding(.horizontal, 12)
    }

    private func categoryCell(_ category: QianjiCategoryRecord) -> some View {
        let childrenExist = !entryCategories(catalog.children(of: category)).isEmpty
        return categoryCell(name: category.name, isSelected: selectedCategoryID == category.id, childrenExist: childrenExist) {
            selectedCategoryID = category.id
            if childrenExist { categoryPath.append(category) }
        }
    }

    private func categoryCell(
        name: String,
        isSelected: Bool,
        childrenExist: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                CategoryBadge(name: name, isSelected: isSelected, tint: tint)

                Text(name)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular, design: .rounded))
                    .foregroundColor(isSelected ? tint : Color(uiColor: .secondaryLabel))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, minHeight: 61)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(isSelected ? "已选中" : (childrenExist ? "含有下级分类" : ""))
        .accessibilityHint(childrenExist ? "双击展开下级分类" : "双击选择分类")
    }

    private func bottomControls(keyHeight: CGFloat) -> some View {
        VStack(spacing: 8) {
            chipRow
            noteAndAmountRow
            keypad(keyHeight: keyHeight)
        }
        .padding(.horizontal, 12)
        .padding(.top, 20)
        .padding(.bottom, 5)
        .background(background)
    }

    private var chipRow: some View {
        HStack(spacing: 8) {
            chip(title: bookTitle, symbol: "book.closed") { showBookPicker = true }
                .layoutPriority(-1)
            chip(title: dateTitle, symbol: "calendar") { showDatePicker = true }
                .fixedSize(horizontal: true, vertical: false)
            Button {
                presentAlert(title: "今天还能花", message: "额度按日常月预算和已记消费计算。存款与固定支出单独预留。")
            } label: {
                DailyAllowanceInlineBalance()
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(secondaryBackground, in: Capsule())
            }
            .buttonStyle(.plain)
            .layoutPriority(1)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityLabel("账本、日期与今日可花")
    }

    private func chip(title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                Text(title)
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundColor(Color(uiColor: .secondaryLabel))
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .background(secondaryBackground, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private var noteAndAmountRow: some View {
        HStack(spacing: 12) {
            TextField("点此输入备注…", text: $note)
                .font(.system(size: 16, design: .rounded))
                .foregroundColor(Color(uiColor: .label))
                .textInputAutocapitalization(.sentences)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($noteFieldFocused)
                .onSubmit { noteFieldFocused = false }
                .accessibilityLabel("账单备注")

            VStack(alignment: .trailing, spacing: 3) {
                Text(amount.displayText)
                    .font(.system(size: 26, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .frame(minWidth: 83, alignment: .trailing)
                    .accessibilityLabel("金额 \(amount.displayText) 元")
            }
        }
        .padding(.horizontal, 15)
        .frame(height: 72)
        .background(secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func keypad(keyHeight: CGFloat) -> some View {
        let rows: [[QuickEntryKey]] = [
            [.digit(1), .digit(2), .digit(3), .delete],
            [.digit(4), .digit(5), .digit(6), .subtract],
            [.digit(7), .digit(8), .digit(9), .add],
            [.record, .digit(0), .decimal, .save]
        ]

        return VStack(spacing: 8) {
            ForEach(rows.indices, id: \.self) { rowIndex in
                HStack(spacing: 8) {
                    ForEach(rows[rowIndex]) { key in
                        keyButton(key, height: keyHeight)
                    }
                }
            }
        }
    }

    private func keyButton(_ key: QuickEntryKey, height: CGFloat) -> some View {
        Button {
            handle(key)
        } label: {
            Group {
                switch key {
                case let .digit(value):
                    Text(String(value))
                        .font(.system(size: 24, weight: .regular, design: .rounded))
                case .delete:
                    Image(systemName: "delete.left")
                        .font(.system(size: 22, weight: .medium))
                        .accessibilityLabel("删除")
                case .subtract:
                    Text("−").font(.system(size: 27, weight: .regular, design: .rounded))
                case .add:
                    Text("+").font(.system(size: 27, weight: .regular, design: .rounded))
                case .record:
                    Text("保存并再记").font(.system(size: 13, weight: .medium, design: .rounded))
                case .decimal:
                    Text(".").font(.system(size: 27, weight: .regular, design: .rounded))
                case .save:
                    Text("保存").font(.system(size: 17, weight: .semibold, design: .rounded))
                }
            }
            .foregroundColor(key.isSave ? tint : Color(uiColor: .secondaryLabel))
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isSaving)
        .accessibilityLabel(key.accessibilityTitle)
        .accessibilityHint(key == .record ? "保存当前账单后清空金额和备注，可继续记录" : "")
    }

    private func handle(_ key: QuickEntryKey) {
        switch key {
        case let .digit(value):
            if !amount.appendDigit(value) {
                presentAlert(title: "金额超出范围", message: "单笔金额不能超过 1,000 万元。")
            }
        case .decimal:
            amount.appendDecimalPoint()
        case .delete:
            amount.deleteLast()
        case .add:
            amount.setOperation(.add)
        case .subtract:
            amount.setOperation(.subtract)
        case .record:
            save(keepOpen: true)
        case .save:
            save(keepOpen: false)
        }
    }

    private func save(keepOpen: Bool) {
        guard !isSaving else { return }
        guard let cents = amount.resultCents, cents > 0, cents <= QuickEntryAmountInput.maximumCents else {
            presentAlert(title: "金额无效", message: "请输入大于 0 的金额，单笔金额不能超过 1,000 万元。")
            return
        }
        guard isFixedExpense ? selectedFixedExpense != nil : selectedCategory?.income == income else {
            presentAlert(title: "请选择分类", message: "请先选择这笔账单的分类。")
            return
        }
        guard !context.hasChanges else {
            presentAlert(title: "暂不能保存", message: "本机还有其他未保存修改。请先退出并完成这些修改，再记录这笔账单。")
            return
        }

        isSaving = true
        defer { isSaving = false }

        do {
            let managedCategory: Category
            let categoryName: String
            if isFixedExpense, let selectedFixedExpense {
                managedCategory = try catalog.managedFixedExpenseCategory(named: selectedFixedExpense, context: context)
                categoryName = selectedFixedExpense
            } else if let sourceCategory = selectedCategory {
                managedCategory = try catalog.managedCategory(for: sourceCategory, context: context)
                categoryName = sourceCategory.name
            } else {
                return
            }
            let transaction = Transaction(context: context)
            let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
            transaction.note = trimmedNote.isEmpty ? categoryName : trimmedNote
            transaction.category = managedCategory
            transaction.income = income
            transaction.amount = Double(cents) / 100
            transaction.id = UUID()
            transaction.date = date
            transaction.createdAt = Date()

            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = beijingTimeZone
            transaction.day = calendar.startOfDay(for: date)
            let monthComponents = calendar.dateComponents([.year, .month], from: date)
            transaction.month = calendar.date(from: monthComponents)
            transaction.onceRecurring = false
            transaction.recurringType = 0
            transaction.recurringCoefficient = 1

            dataController.save()
            if let error = dataController.saveError {
                context.rollback()
                dataController.saveError = nil
                presentAlert(title: "账单保存失败", message: error)
                return
            }


            if keepOpen {
                amount.reset()
                note = ""
                noteFieldFocused = false
                showToast = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    showToast = false
                }
            } else {
                dismiss()
            }
        } catch {
            context.rollback()
            dataController.saveError = nil
            presentAlert(title: "账单保存失败", message: error.localizedDescription)
        }
    }

    private var bookPicker: some View {
        NavigationView {
            Group {
                if catalog.books.isEmpty {
                    Text(catalog.errorMessage ?? "同步钱迹分类后，这里会显示可选账本。")
                        .font(.system(size: 15, design: .rounded))
                        .foregroundColor(Color(uiColor: .secondaryLabel))
                        .multilineTextAlignment(.center)
                        .padding(24)
                } else {
                    List(catalog.books, id: \.id) { book in
                        Button {
                            if catalog.selectBook(id: book.id) {
                                selectedFixedExpense = nil
                                categoryPath.removeAll()
                                selectedCategoryID = currentRoots.first?.id
                            }
                            showBookPicker = false
                        } label: {
                            HStack(spacing: 10) {
                                Text(book.name)
                                    .foregroundColor(Color(uiColor: .label))
                                Spacer()
                                if book.id == catalog.selectedBookID {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(tint)
                                }
                            }
                            .frame(minHeight: 36)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("选择账本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { showBookPicker = false }
                }
            }
        }
    }

    private var datePickerSheet: some View {
        NavigationView {
            VStack {
                DatePicker("记账日期", selection: $date, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .environment(\.calendar, beijingCalendar)
                    .environment(\.timeZone, beijingTimeZone)
                    .padding(.horizontal, 8)
                Spacer(minLength: 0)
            }
            .padding(.top, 10)
            .navigationTitle("记账日期")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("今天") { date = Date.now }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { showDatePicker = false }
                }
            }
        }
    }

    private func selectDefaultCategoryIfNeeded() {
        guard selectedCategory == nil else { return }
        selectedCategoryID = currentRoots.first?.id
    }

    private func requestCategorySync() {
        if hubClient.isAuthenticated {
            startAuthenticatedCategorySync()
        } else {
            showConnection = true
        }
    }

    private func startAuthenticatedCategorySync() {
        guard !hubClient.isSyncingCategories else { return }
        guard let onRequestSync else {
            presentAlert(title: "暂不能同步", message: "分类同步入口尚未连接。请稍后重试。")
            return
        }
        onRequestSync()
    }

    private func presentAlert(title: String, message: String) {
        alertTitle = title
        alertMessage = message
        showingAlert = true
    }
}

private enum ExpenseGroup: Equatable {
    case living
    case fixed
}

private enum EntryMode: Equatable {
    case expense
    case income
    case transfer
}

private enum QuickEntryKey: Identifiable, Equatable {
    case digit(Int)
    case delete
    case subtract
    case add
    case record
    case decimal
    case save

    var id: String {
        switch self {
        case let .digit(value): return "digit-\(value)"
        case .delete: return "delete"
        case .subtract: return "subtract"
        case .add: return "add"
        case .record: return "record"
        case .decimal: return "decimal"
        case .save: return "save"
        }
    }

    var isSave: Bool { self == .save }

    var accessibilityTitle: String {
        switch self {
        case let .digit(value): return String(value)
        case .delete: return "删除最后一位"
        case .subtract: return "减号"
        case .add: return "加号"
        case .record: return "保存并再记"
        case .decimal: return "小数点"
        case .save: return "保存账单"
        }
    }
}

enum QuickEntryOperation: Equatable {
    case add
    case subtract
}

/// Stores each typed operand as decimal text and performs arithmetic in integer cents.
struct QuickEntryAmountInput {
    static let maximumCents: Int64 = 1_000_000_000

    private(set) var currentText = "0"
    private var currentOperandHasInput = false
    private var accumulator: Int64?
    private var operation: QuickEntryOperation?

    var resultCents: Int64? {
        guard let current = Self.cents(from: currentText) else { return nil }
        guard let accumulator, let operation else { return current }
        return Self.apply(operation, lhs: accumulator, rhs: current)
    }

    var displayText: String {
        guard let result = resultCents else { return "超出限额" }
        if operation == nil && !currentText.contains(".") && currentOperandHasInput {
            return Self.formatInput(currentText)
        }
        if operation == nil && currentText.hasSuffix(".") {
            return currentText
        }
        return Self.format(result)
    }

    mutating func appendDigit(_ digit: Int) -> Bool {
        guard (0...9).contains(digit) else { return false }
        var candidate = currentText
        if !currentOperandHasInput {
            candidate = String(digit)
        } else if candidate.hasSuffix(".") || candidate.contains(".") {
            let decimalCount = candidate.split(separator: ".", omittingEmptySubsequences: false).last?.count ?? 0
            guard decimalCount < 2 else { return true }
            candidate.append(String(digit))
        } else if candidate == "0" {
            candidate = String(digit)
        } else {
            candidate.append(String(digit))
        }

        guard let cents = Self.cents(from: candidate), cents <= Self.maximumCents else { return false }
        currentText = candidate
        currentOperandHasInput = true
        return true
    }

    mutating func appendDecimalPoint() {
        guard !currentText.contains(".") else { return }
        if !currentOperandHasInput {
            currentText = "0."
        } else {
            currentText.append(".")
        }
        currentOperandHasInput = true
    }

    mutating func deleteLast() {
        guard currentOperandHasInput else {
            if operation != nil {
                accumulator = nil
                operation = nil
                currentText = "0"
            }
            return
        }
        currentText.removeLast()
        if currentText.isEmpty || currentText == "-" {
            currentText = "0"
            currentOperandHasInput = false
        } else if currentText == "0." {
            currentText = "0"
            currentOperandHasInput = false
        }
    }

    mutating func setOperation(_ nextOperation: QuickEntryOperation) {
        guard let current = Self.cents(from: currentText) else { return }
        if let accumulator, let operation {
            guard currentOperandHasInput else {
                self.operation = nextOperation
                return
            }
            guard let result = Self.apply(operation, lhs: accumulator, rhs: current) else { return }
            self.accumulator = result
        } else {
            accumulator = current
        }
        operation = nextOperation
        currentText = "0"
        currentOperandHasInput = false
    }

    mutating func reset() {
        currentText = "0"
        currentOperandHasInput = false
        accumulator = nil
        operation = nil
    }

    private static func cents(from text: String) -> Int64? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return nil }
        guard let whole = Int64(parts.first ?? "0") else { return nil }
        guard whole >= 0, whole <= maximumCents / 100 else { return nil }
        let fractionalPart = parts.count == 2 ? String(parts[1]) : ""
        guard fractionalPart.count <= 2, fractionalPart.allSatisfy(\.isNumber) else { return nil }
        let paddedFraction = (fractionalPart + "00").prefix(2)
        let fraction = Int64(paddedFraction) ?? 0
        let result = whole * 100 + fraction
        return result <= maximumCents ? result : nil
    }

    private static func apply(_ operation: QuickEntryOperation, lhs: Int64, rhs: Int64) -> Int64? {
        let result: Int64
        switch operation {
        case .add:
            let addition = lhs.addingReportingOverflow(rhs)
            guard !addition.overflow else { return nil }
            result = addition.partialValue
        case .subtract:
            let subtraction = lhs.subtractingReportingOverflow(rhs)
            guard !subtraction.overflow else { return nil }
            result = subtraction.partialValue
        }
        return abs(result) <= maximumCents ? result : nil
    }

    private static func format(_ cents: Int64) -> String {
        let sign = cents < 0 ? "−" : ""
        let magnitude = abs(cents)
        return "\(sign)\(magnitude / 100).\(String(format: "%02lld", magnitude % 100))"
    }

    private static func formatInput(_ text: String) -> String {
        guard let cents = cents(from: text) else { return "超出限额" }
        return format(cents)
    }
}
