//
//  ImportDataView.swift
//  dime
//
//  Created by Rafael Soh on 21/8/23.
//

import ConfettiSwiftUI
import CoreData
import Foundation
import SwiftUI
import UIKit
import WidgetKit
import UniformTypeIdentifiers

struct ColumnLabel {
    let image: String
    let label: String
    let colorName: String
}

enum ProcessingState {
    case loading, success, error
}

private enum LedgerImportFailure: LocalizedError {
    case emptyFile
    case tooFewColumns(Int)
    case inconsistentColumns(row: Int, expected: Int, actual: Int)
    case invalidColumnSelection
    case unmappedCategory(row: Int, name: String)
    case invalidCategoryMapping(String)
    case invalidDate(row: Int, value: String)
    case invalidAmount(row: Int, value: String)
    case unavailableCategory(String)
    case invalidMonth(row: Int)

    var errorDescription: String? {
        switch self {
        case .emptyFile:
            return "CSV 文件中没有可导入的账单记录。"
        case .tooFewColumns(let count):
            return "每行至少需要 4 列，当前只有 \(count) 列。"
        case let .inconsistentColumns(row, expected, actual):
            return "CSV 第 \(row) 行有 \(actual) 列，其他行有 \(expected) 列。请检查文件后重试，本次没有导入任何记录。"
        case .invalidColumnSelection:
            return "所选列无效。请重新选择分类、备注、日期和金额列。"
        case let .unmappedCategory(row, name):
            return "CSV 第 \(row) 行的分类“\(name)”尚未关联。请完成分类关联后重试，本次没有导入任何记录。"
        case .invalidCategoryMapping(let name):
            return "分类“\(name)”关联无效。请将它关联到同为收入或支出的分类。"
        case let .invalidDate(row, value):
            return "CSV 第 \(row) 行的日期“\(value)”无效。请检查日期格式后重试，本次没有导入任何记录。"
        case let .invalidAmount(row, value):
            return "CSV 第 \(row) 行的金额“\(value)”无效。金额请填写有限数字，本次没有导入任何记录。"
        case .unavailableCategory(let name):
            return "关联分类“\(name)”已不可用。请重新选择分类后再试，本次没有导入任何记录。"
        case .invalidMonth(let row):
            return "CSV 第 \(row) 行的日期无法识别所属月份。请检查日期后重试。"
        }
    }
}

private struct ValidatedLedgerRow {
    let note: String
    let categoryName: String
    let income: Bool
    let amount: Double
    let date: Date
    let day: Date
    let month: Date
}

private struct LedgerCategoryMapping {
    let objectID: NSManagedObjectID
    let income: Bool
}

struct MatchedCategory: Hashable {
    let excelValue: String
    var income: Bool
    var category: Category?

    mutating func toggleIncome() {
        income = !income
    }
}

extension Sequence where Iterator.Element: Hashable {
    func unique() -> [Iterator.Element] {
        var seen: Set<Iterator.Element> = []
        return filter { seen.insert($0).inserted }
    }
}

struct ImportDataView: View {
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var dataController: DataController

    @State private var exportSample = false
    @State private var importing = false
    @State private var hasStartedImport = false

    @State private var data = ""
    @State private var rows = [[String]]()
    @State private var numberOfRows: Int = 0
    @State private var displayedColumns = [[String]]()
    @State private var columns = [[String]]()

    @State private var remainingColumns = [Int]()
    @State private var selectedColumns = [Int]()

    var indexColumnWidth: CGFloat {
        let additionalPadding: Double

        if dynamicTypeSize > .xLarge {
            additionalPadding = 10
        } else {
            additionalPadding = 0
        }

        if numberOfRows < 10 {
            return "9".widthOfRoundedString(size: 15, weight: .bold) + 16.0 + additionalPadding
        } else if numberOfRows < 100 {
            return "99".widthOfRoundedString(size: 15, weight: .bold) + 16.0 + additionalPadding
        } else {
            return "999".widthOfRoundedString(size: 15, weight: .bold) + 16.0 + additionalPadding
        }
    }

    @State var progress = 1

    @State var selectedColumn = 0
    @State var columnSelectionCompleted = false
    @State var sampleDateString = ""
    @State var dateFormatString = ""
    @State var validDateFormatString = false
    @State var uniqueCategories: [MatchedCategory] = .init()

    @State var processingState = ProcessingState.loading
    @State var errorMessage = "日期格式无效，请检查日期列后重试。"
    @State var confettiNumber = 0

    var numberOfLinkedCategories: Int {
        uniqueCategories.filter { $0.category != nil }.count
    }

    @State private var showingImportError = false
    @State private var importErrorMessage = ""

    @State var showingCategoryView = false
    @State var pageIndex = 0

    // just for the adding of transactions
    @State var income = false

    @Environment(\.dynamicTypeSize) var dynamicTypeSize

    var columnWidth: CGFloat {
        if dynamicTypeSize > .xLarge {
            return 150
        } else {
            return 100
        }
    }

    let instructions: [InstructionHeadings] = [
        InstructionHeadings(title: "导入账单", subtitle: "请选择包含金额、备注、日期和分类的 CSV 文件。"),
        InstructionHeadings(title: "选择分类列", subtitle: "请选择与账单分类对应的那一列。"),
        InstructionHeadings(title: "选择备注列", subtitle: "请选择与账单备注对应的那一列。"),
        InstructionHeadings(title: "选择日期列", subtitle: "请选择与账单日期对应的那一列。"),
        InstructionHeadings(title: "选择金额列", subtitle: "请选择与账单金额对应的那一列。"),
        InstructionHeadings(title: "设置日期格式", subtitle: "请按示例输入日期列使用的格式。"),
        InstructionHeadings(title: "关联分类", subtitle: "请将文件中的分类关联到 Dime 中对应的分类。"),
        InstructionHeadings(title: "正在导入", subtitle: "正在保存账单，请稍候。")
    ]

    let labels: [ColumnLabel] = [
        ColumnLabel(image: "square.grid.2x2.fill", label: "分类", colorName: "Category"),
        ColumnLabel(image: "doc.plaintext.fill", label: "备注", colorName: "Note"),
        ColumnLabel(image: "calendar", label: "日期", colorName: "Date"),
        ColumnLabel(image: "dollarsign.circle.fill", label: "金额", colorName: "Amount")
    ]

    let pointers = [
        "金额列请填写数字，不要包含货币符号或千位分隔符。",
        "日期格式请保持一致；不含时间的日期按北京时间当天 00:00 处理。",
        "备注或分类中可以包含逗号、引号和换行，无需手动删除，CSV 会按规则读取。"
    ]

    var incomeCategories: [Category] {
        dataController.getAllCategories(income: true)
    }

    var expenseCategories: [Category] {
        dataController.getAllCategories(income: false)
    }

    var body: some View {
        VStack(spacing: 0) {
            if progress >= 8 {
                VStack(spacing: 15) {
                    switch processingState {
                    case .loading:
                        ProgressView()
                            .controlSize(.large)
                            .scaleEffect(0.8)

                        Text("正在导入")
                            .font(.system(.title2, design: .rounded).weight(.medium))

//                            .font(.system(size: 22, weight: .medium, design: .rounded))
                            .foregroundColor(Color.SubtitleText)
                    case .success:

                        Image(systemName: "checkmark")
                            .font(.system(.title2, design: .rounded).weight(.semibold))

//                            .font(.system(size: 21, weight: .semibold, design: .rounded))
                            .foregroundColor(Color.IncomeGreen)
                            .frame(width: 35, height: 35)
                            .background(Color.IncomeGreen.opacity(0.3), in: Circle())

                        Text("导入成功")
                            .font(.system(.title2, design: .rounded).weight(.medium))

//                            .font(.system(size: 22, weight: .medium, design: .rounded))
                            .foregroundColor(Color.IncomeGreen)
                    case .error:
                        Image(systemName: "x")
                            .font(.system(.title2, design: .rounded).weight(.semibold))

//                            .font(.system(size: 21, weight: .semibold, design: .rounded))
                            .foregroundColor(Color.AlertRed)
                            .frame(width: 35, height: 35)
                            .background(Color.Alert.opacity(0.3), in: Circle())

                        Text("导入失败")
                            .font(.system(.title2, design: .rounded).weight(.medium))

//                            .font(.system(size: 22, weight: .medium, design: .rounded))
                            .foregroundColor(Color.PrimaryText)

                        Text(errorMessage)
                            .font(.system(.subheadline, design: .rounded).weight(.medium))

//                            .font(.system(size: 15, weight: .medium, design: .rounded))
                            .foregroundColor(Color.SubtitleText)

                        Button {
                            hasStartedImport = false
                            processingState = .loading
                            withAnimation(.interactiveSpring(response: 0.6, dampingFraction: 0.8, blendDuration: 0.8)) {
                                progress = 7
                            }
                        } label: {
                            Text("返回检查")
                                .font(.system(.body, design: .rounded).weight(.semibold))
                                .foregroundColor(Color.LightIcon)
                                .padding(.horizontal, 20)
                                .frame(height: 44)
                                .background(Color.DarkBackground, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                        .buttonStyle(BouncyButton(duration: 0.2, scale: 0.9))
                    }
                }
                .frame(maxHeight: .infinity)
            } else {
                HStack {
                    if #available(iOS 17.0, *) {
                        Button {
                            if progress == 2 {
                                withAnimation(.interactiveSpring(response: 0.6, dampingFraction: 0.8, blendDuration: 0.8)) {
                                    progress -= 1
                                }
                            } else if progress > 6 {
                                guard !hasStartedImport || processingState == .error else { return }
                                withAnimation(.interactiveSpring(response: 0.6, dampingFraction: 0.8, blendDuration: 0.8)) {
                                    progress -= 1
                                    if processingState == .error {
                                        hasStartedImport = false
                                    }
                                }
                            } else if progress > 2 {
                                withAnimation(.interactiveSpring(response: 0.6, dampingFraction: 0.8, blendDuration: 0.8)) {
                                    if let removedColumn = selectedColumns.popLast() {
                                        remainingColumns.append(removedColumn)
                                        remainingColumns.sort()
                                        selectedColumn = remainingColumns.first ?? 0
                                        columnSelectionCompleted = false

                                        progress -= 1
                                    }
                                }
                            } else {
                                dismiss()
                            }
                        } label: {
                            Image(systemName: progress > 1 ? "chevron.left" : "xmark")
                                .font(.system(.callout, design: .rounded).weight(.semibold))

                                .foregroundColor(Color.SubtitleText)
                                .padding(8)
                                .background(Color.SecondaryBackground, in: Circle())
                        }
                        .accessibilityLabel(progress > 1 ? "上一步" : "关闭")
                        .contentTransition(.symbolEffect(.replace.downUp.wholeSymbol))
                    } else {
                        Button {
                            if progress > 1 {
                                withAnimation(.interactiveSpring(response: 0.6, dampingFraction: 0.8, blendDuration: 0.8)) {
                                    progress -= 1
                                }
                            } else {
                                dismiss()
                            }
                        } label: {
                            Image(systemName: progress > 1 ? "chevron.left" : "xmark")
                                .font(.system(.callout, design: .rounded).weight(.semibold))
                                .foregroundColor(Color.SubtitleText)
                                .padding(8)
                                .background(Color.SecondaryBackground, in: Circle())
                        }
                        .accessibilityLabel(progress > 1 ? "上一步" : "关闭")
                    }

                    Spacer()

                    CustomCapsuleProgress(percent: Double(progress) / 7, width: 4, topStroke: Color.DarkBackground, bottomStroke: Color.SecondaryBackground)
                        .frame(width: 60)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

                .padding(.bottom, 50)
                .animation(.easeInOut, value: progress > 1)

                VStack(alignment: .leading, spacing: 5) {
                    if progress == 6 {
                        HStack {
                            Text("设置日期格式")
                                .foregroundColor(.PrimaryText)
                                .font(.system(.title2, design: .rounded).weight(.semibold))

//                                .font(.system(size: 26, weight: .semibold, design: .rounded))

                            Spacer()
                        }
                        .frame(maxWidth: .infinity)

                        Text("请参考\(makeAttributedString())，按示例填写日期列使用的格式。")
                            .foregroundColor(.SubtitleText)
                            .font(.system(.body, design: .rounded).weight(.medium))

//                            .font(.system(size: 17, weight: .medium, design: .rounded))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        HStack {
                            Text(instructions.indices.contains(progress - 1) ? instructions[progress - 1].title : "导入账单")
                                .foregroundColor(Color.PrimaryText)
                                .font(.system(.title2, design: .rounded).weight(.semibold))

//                                .font(.system(size: 26, weight: .semibold, design: .rounded))

                            if progress == 7 {
                                Button {
                                    showingCategoryView = true
                                } label: {
                                    Image(systemName: "plus")
                                        .font(.system(.footnote, design: .rounded).weight(.semibold))
                                        .foregroundColor(Color.SubtitleText)
                                        .padding(4)
                                        .background(Color.SecondaryBackground, in: Circle())
                                        .contentShape(Circle())
                                }
                                .accessibilityLabel("添加分类")
                            }

                            Spacer()
                        }
                        .frame(maxWidth: .infinity)

                        Text(instructions.indices.contains(progress - 1) ? instructions[progress - 1].subtitle : "请检查并导入账单。")
                            .foregroundColor(.SubtitleText)
                            .font(.system(.body, design: .rounded).weight(.medium))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(height: UIScreen.main.bounds.size.height / (dynamicTypeSize > .xLarge ? 5.3 : 5.8), alignment: .top)
                .padding(.bottom, 10)

                if progress == 1 {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(.subheadline, design: .rounded).weight(.medium))

//                            .font(.system(size: 15, weight: .semibold, design: .rounded))

                        Text("导入提示")
                            .font(.system(.body, design: .rounded).weight(.semibold))

//                            .font(.system(size: 17, weight: .semibold, design: .rounded))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(12)
                    .foregroundColor(Color.IncomeGreen)
                    .background(Color.IncomeGreen.opacity(0.23), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .padding(.bottom, 20)

                    Text("注意：同一 CSV 文件重复导入会生成重复账单，请勿重复导入。")
                        .font(.system(.footnote, design: .rounded).weight(.semibold))
                        .foregroundColor(Color.AlertRed)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(Color.AlertRed.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .padding(.bottom, 10)

                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 22) {
                            ForEach(pointers.indices, id: \.self) { index in
                                PointerView(number: index + 1, text: pointers[index])
                            }
                        }
                    }
                } else if progress < 6 {
                    VStack(spacing: 10) {
                        Text("CSV 内容预览")
                            .font(.system(.subheadline, design: .rounded).weight(.semibold))

//                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundColor(Color.SubtitleText)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 0) {
                                VStack(spacing: 0) {
                                    ForEach(0 ..< (numberOfRows + 1)) { number in
                                        if number == 0 {
                                            Rectangle()
                                                .fill(Color.PrimaryBackground)
                                                .frame(width: indexColumnWidth, height: 30, alignment: .leading)
                                        } else {
                                            Text("\(number)")
                                                .foregroundStyle(Color.SubtitleText)
                                                .font(.system(.subheadline, design: .rounded).weight(.bold))

//                                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                                .padding(.horizontal, 8)
                                                .frame(width: indexColumnWidth, height: 30, alignment: .leading)
                                                .overlay(Rectangle().stroke(Color.Outline, lineWidth: 1))
                                        }
                                    }
                                }
                                .background(Color.SecondaryBackground.opacity(0.6))

                                HStack(spacing: 0) {
                                    ForEach(displayedColumns.indices, id: \.self) { columnIndex in

                                        VStack(spacing: 0) {
                                            if selectedColumns.contains(columnIndex) {
                                                if let index = selectedColumns.firstIndex(of: columnIndex) {
                                                    HStack(spacing: 4.5) {
                                                        Image(systemName: labels[index].image)
                                                            .font(.system(.caption, design: .rounded).weight(.semibold))

//                                                            .font(.system(size: 12, weight: .semibold, design: .rounded))

                                                        Text(labels[index].label)
                                                            .font(.system(.subheadline, design: .rounded).weight(.semibold))

//                                                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                                                            .frame(maxWidth: .infinity, alignment: .leading)
                                                    }
                                                    .padding(.horizontal, 10)
                                                    .frame(width: columnWidth, height: 30, alignment: .leading)
                                                .foregroundColor(Color(labels[index].colorName))
                                                    .background(Color(labels[index].colorName).opacity(0.23), in: RoundedCorner(radius: 10, corners: [.topLeft, .topRight]))
                                                }
                                            } else {
                                                Rectangle()
                                                    .fill(Color.PrimaryBackground)
                                                    .frame(width: columnWidth, height: 30, alignment: .leading)
                                            }

                                            VStack(spacing: 0) {
                                                ForEach(displayedColumns[columnIndex], id: \.self) { value in
                                                    Text(value)
                                                        .foregroundStyle(Color.PrimaryText)
                                                        .font(.system(.subheadline, design: .rounded).weight(.medium))

//                                                        .font(.system(size: 15, weight: .medium, design: .rounded))
                                                        .padding(.horizontal, 8)
                                                        .frame(width: columnWidth, height: 30, alignment: .leading)
                                                        .overlay(Rectangle().stroke(Color.Outline, lineWidth: 1))
                                                    //
                                                }
                                            }
                                            .onTapGesture {
                                                if progress >= 2 {
                                                    if remainingColumns.contains(columnIndex) {
                                                        withAnimation {
                                                            selectedColumn = columnIndex
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                                .overlay(alignment: .leading) {
                                    if !columnSelectionCompleted,
                                       (2 ..< 6).contains(progress),
                                       labels.indices.contains(progress - 2) {
                                        VStack(spacing: 0) {
                                            HStack(spacing: 4.5) {
                                                Image(systemName: labels[progress - 2].image)
                                                    .font(.system(.caption, design: .rounded).weight(.semibold))

//                                                    .font(.system(size: 12, weight: .semibold, design: .rounded))

                                                Text(labels[progress - 2].label)
                                                    .font(.system(.subheadline, design: .rounded).weight(.semibold))

//                                                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                            }
                                            .padding(.horizontal, 10)
                                            .frame(width: columnWidth + 2, height: 30, alignment: .leading)
                                            .foregroundColor(Color.LightIcon)
                                            .background(Color.DarkBackground, in: RoundedCorner(radius: 10, corners: [.topLeft, .topRight]))

                                            Rectangle()
                                                .stroke(Color.DarkBackground, lineWidth: 2)
                                                .frame(width: columnWidth)
                                                .frame(maxHeight: .infinity)
                                        }
                                        .offset(x: CGFloat(CGFloat(selectedColumn) * columnWidth))
                                    }
                                }
                            }
                            .padding(2)
                        }
                    }
                } else if progress == 6 {
                    VStack(spacing: 10) {
                        Text("日期列示例")
                            .font(.system(.subheadline, design: .rounded).weight(.semibold))

//                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundColor(Color.SubtitleText)

                        Text(sampleDateString)
                            .font(.system(.title3, design: .rounded).weight(.semibold))

//                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                            .foregroundColor(Color.PrimaryText)
                            .frame(width: 300, height: 40)
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .stroke(Color.Outline, lineWidth: 2)
                            )
                            .padding(.bottom, 30)

                        HStack(spacing: 7) {
                            Image(systemName: "calendar")
                                .font(.system(.callout, design: .rounded).weight(.semibold))

//                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(Color.SubtitleText)

                            TextField("日期格式，例如 yyyy-MM-dd", text: $dateFormatString)
                                .foregroundColor(Color.PrimaryText)
                                .font(.system(.title3, design: .rounded).weight(.semibold))

//                                .font(.system(size: 20, weight: .semibold, design: .rounded))
                                .frame(maxWidth: .infinity)

                            if validDateFormatString {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(.callout, design: .rounded).weight(.semibold))

//                                        .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(Color.IncomeGreen)
                            } else if !validDateFormatString && dateFormatString != "" {
                                ProgressView()
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(width: 300, height: 40)
                        .background {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .stroke(Color.SubtitleText, lineWidth: 2)
                                .background(Color.SecondaryBackground, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                        .onChange(of: dateFormatString) { newValue in
                            let dateFormatter = makeImportDateFormatter(newValue)
                            let sample = sampleDateString.trimmingCharacters(in: .whitespacesAndNewlines)
                            if let parsedDate = dateFormatter.date(from: sample) {
                                validDateFormatString = !newValue.isEmpty && dateFormatter.string(from: parsedDate) == sample
                            } else {
                                validDateFormatString = false
                            }
                        }
                    }
                } else if progress == 7 {
                    VStack(spacing: 10) {
                        Text("\(numberOfLinkedCategories)/\(uniqueCategories.count) 个分类已关联")
                            .font(.system(.subheadline, design: .rounded).weight(.semibold))

//                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundColor(Color.SubtitleText)

                        TabView(selection: $pageIndex) {
                            ForEach(uniqueCategories.indices, id: \.self) { categoryIndex in
                                VStack(spacing: 20) {
                                    HStack(spacing: 8) {
                                        Text(uniqueCategories[categoryIndex].excelValue)
                                            .font(.system(.title3, design: .rounded).weight(.semibold))

                                            .lineLimit(1)
//                                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                                            .foregroundColor(Color.PrimaryText)
//                                            .frame(height: 36)
                                            .padding(.vertical, 6)
                                            .padding(.horizontal, 10)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .strokeBorder(Color.Outline, lineWidth: 2)
                                            )
                                            .minimumScaleFactor(0.7)

                                        if let unwrappedCategory = uniqueCategories[categoryIndex].category {
                                            HStack(spacing: 8) {
                                                Image(systemName: "triangle.fill")
                                                    .rotationEffect(Angle(degrees: 90))
                                                    .font(.system(size: 12, weight: .regular, design: .rounded))
                                                    .foregroundColor(Color.SubtitleText)

                                                HStack(spacing: 5) {
                                                    Text(unwrappedCategory.wrappedEmoji)
//                                                        .font(.system(size: 15))
                                                        .font(.system(.subheadline, design: .rounded))

                                                    Text(unwrappedCategory.wrappedName)
                                                        .font(.system(.title3, design: .rounded).weight(.semibold))

                                                        .lineLimit(1)

//                                                        .font(.system(size: 19, weight: .semibold, design: .rounded))
                                                }
                                                .padding(.vertical, 6)
                                                .padding(.horizontal, 10)
//                                                .frame(height: 36)
                                                .foregroundColor(Color(hex: unwrappedCategory.wrappedColour))
                                                .background(Color(hex: unwrappedCategory.wrappedColour).opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                                .minimumScaleFactor(0.7)
                                            }
                                            .transition(.opacity)
                                        }
                                    }
                                    .drawingGroup()

                                    MatchCategoryStepperView(category: $uniqueCategories[categoryIndex].category, categories: uniqueCategories[categoryIndex].income ? incomeCategories : expenseCategories, pageIndex: $pageIndex, maxIndex: uniqueCategories.count)
                                        .overlay(alignment: .bottomTrailing) {
                                            let income = uniqueCategories[categoryIndex].income

                                            ZStack {
                                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                    .fill(Color.PrimaryBackground)

                                                Image(systemName: income ? "plus" : "minus")
                                                    .font(.system(size: 18, weight: .semibold))
                                                    .foregroundColor(income ? Color.IncomeGreen : Color.AlertRed)
                                                    .frame(width: 30, height: 30)
                                                    .background(income ? Color.IncomeGreen.opacity(0.23) : Color.AlertRed.opacity(0.23), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                            }
                                            .frame(width: 30, height: 30)
                                            .contentShape(Rectangle())
                                            .onTapGesture {
                                                uniqueCategories[categoryIndex].income.toggle()
                                            }
                                            .padding(12)
                                        }

                                    Spacer()
                                }
                                .padding(10)
                                .tag(categoryIndex)
                            }
                        }
                        .tabViewStyle(.page(indexDisplayMode: .always))
                        .frame(height: 390)
                    }
                }

                Spacer()

                if progress == 1 {
                    VStack(spacing: 13) {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()

                            importing = true

                        } label: {
                            HStack(spacing: 6) {
                                Text("选择账单文件")
                                    .font(.system(.title3, design: .rounded).weight(.semibold))

//                                    .font(.system(size: 19, weight: .semibold, design: .rounded))

                                Image(systemName: "square.and.arrow.up.fill")
                                    .font(.system(.subheadline, design: .rounded).weight(.semibold))

//                                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                            }
                            .frame(height: 50)
                            .frame(maxWidth: .infinity)
                            .foregroundColor(Color.LightIcon)
                            .background(Color.DarkBackground, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        }
                        .buttonStyle(BouncyButton(duration: 0.2, scale: 0.8))

                        Button {
                            exportSample = true
                        } label: {
                            HStack(spacing: 6) {
//                                Image(systemName: "doc.text")
//                                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                                Text("查看示例 CSV")
                                    .underline()
                                    .font(.system(.body, design: .rounded).weight(.semibold))

//                                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                            }
                            .foregroundColor(Color.SubtitleText)
                        }
                    }

                } else {
                    Button {
                        if progress == 7 {
                            guard !hasStartedImport else { return }
                            if numberOfLinkedCategories == uniqueCategories.count {
                                hasStartedImport = true
                                withAnimation(.interactiveSpring(response: 0.6, dampingFraction: 0.8, blendDuration: 0.8)) {
                                    progress = 8
                                }

                                importData()
                            } else {
                                presentImportError("还有分类没有关联。请完成所有分类关联后再开始导入。")
                            }
                        } else if progress > 5 {
                            withAnimation(.interactiveSpring(response: 0.6, dampingFraction: 0.8, blendDuration: 0.8)) {
                                progress += 1
                            }
                        } else {
                            withAnimation(.interactiveSpring(response: 0.6, dampingFraction: 0.8, blendDuration: 0.8)) {
                                guard !remainingColumns.isEmpty else { return }
                                guard
                                    remainingColumns.contains(selectedColumn),
                                    displayedColumns.indices.contains(selectedColumn),
                                    !displayedColumns[selectedColumn].isEmpty,
                                    selectedColumns.count == progress - 2
                                else {
                                    presentImportError("当前列选择状态无效，请返回上一步重新选择。")
                                    return
                                }

                                if progress == 4 {
                                    let sample = displayedColumns[selectedColumn][0]

                                    guard sample.containsDigits else {
                                        presentImportError("所选日期列没有可识别的日期，请重新选择。")
                                        return
                                    }
                                }

                                if progress == 5 {
                                    let stringColumn = displayedColumns[selectedColumn]

                                    guard validateDoubles(strings: stringColumn) else {
                                        presentImportError("所选金额列包含无效金额，请重新选择。")
                                        return
                                    }
                                }

                                // Remove the selected column and keep the remaining indices valid.
                                guard let index = remainingColumns.firstIndex(of: selectedColumn) else {
                                    presentImportError("找不到所选列，请重新选择。")
                                    return
                                }
                                remainingColumns.remove(at: index)

                                // add to holding pool
                                selectedColumns.append(selectedColumn)

                                if progress < 5 {
                                    guard let nextColumn = remainingColumns.first else {
                                        selectedColumns.removeLast()
                                        remainingColumns.append(selectedColumn)
                                        remainingColumns.sort()
                                        presentImportError("文件可用列数不足，请选择至少包含 4 列的 CSV 文件。")
                                        return
                                    }
                                    selectedColumn = nextColumn
                                }

                                // reset selected column

                                if progress == 5 {
                                    guard
                                        selectedColumns.count == 4,
                                        selectedColumns.indices.contains(2),
                                        let categoryColumnIndex = selectedColumns.first,
                                        columns.indices.contains(categoryColumnIndex)
                                    else {
                                        selectedColumns.removeLast()
                                        remainingColumns.append(selectedColumn)
                                        remainingColumns.sort()
                                        selectedColumn = remainingColumns.first ?? 0
                                        presentImportError("列选择顺序异常，请重新选择分类、备注、日期和金额列。")
                                        return
                                    }
                                    let dateColumnIndex = selectedColumns[2]
                                    guard displayedColumns.indices.contains(dateColumnIndex),
                                          let dateSample = displayedColumns[dateColumnIndex].first else {
                                        selectedColumns.removeLast()
                                        remainingColumns.append(selectedColumn)
                                        remainingColumns.sort()
                                        selectedColumn = remainingColumns.first ?? 0
                                        presentImportError("日期列没有可预览的内容，请重新选择。")
                                        return
                                    }
                                    sampleDateString = dateSample

                                    if let deducedFormat = deduceDateFormat(from: sampleDateString) {
                                        dateFormatString = deducedFormat
                                        validDateFormatString = true
                                    }

                                    uniqueCategories = columns[categoryColumnIndex].unique().map {
                                        MatchedCategory(excelValue: $0, income: false)
                                    }

                                    columnSelectionCompleted = true
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                                        withAnimation {
                                            progress += 1
                                        }
                                    }
                                } else {
                                    progress += 1
                                }
                            }
                        }
                    } label: {
                        Text(progress == 7 ? "开始导入" : "下一步")
                            .font(.system(.title3, design: .rounded).weight(.semibold))

//                            .font(.system(size: 19, weight: .semibold, design: .rounded))
                            .frame(height: 50)
                            .frame(maxWidth: .infinity)
                            .foregroundColor(Color.LightIcon)
                            .background(Color.DarkBackground, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                    .buttonStyle(BouncyButton(duration: 0.2, scale: 0.8))
                }
            }
        }
        .padding(20)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(.keyboard)
        .background(Color.PrimaryBackground)
        .fileImporter(
            isPresented: $importing,
            allowedContentTypes: [.commaSeparatedText]
        ) { result in
            switch result {
            case let .success(file):
                let hasScopedAccess = file.startAccessingSecurityScopedResource()
                defer {
                    if hasScopedAccess {
                        file.stopAccessingSecurityScopedResource()
                    }
                }

                do {
                    guard let message = try String(data: Data(contentsOf: file), encoding: .utf8) else {
                        presentImportError("文件编码无法识别，请使用 UTF-8 编码的 CSV 文件。")
                        return
                    }
                    data = message
                    processCSV()
                } catch {
                    presentImportError("读取所选 CSV 文件失败，请重新选择文件后重试。")
                }
            case let .failure(error):
                guard !isFileImporterCancellation(error) else { return }
                presentImportError("选择 CSV 文件失败，请重试。")
            }
        }
        .sheet(isPresented: $exportSample) {
            if let url = Bundle.main.url(forResource: "sample", withExtension: "csv") {
                ActivityViewController(activityItems: [url])
            }
        }
        .sheet(isPresented: $showingCategoryView) {
            if #available(iOS 16.0, *) {
                NewCategoryAlert(income: $income, bottomSpacers: false, budgetMode: false)
                    .presentationDetents([.height(270)])
            } else {
                NewCategoryAlert(income: $income, bottomSpacers: true, budgetMode: false)
            }
        }
        .onChange(of: processingState) { newValue in
            if newValue == .success {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    dismiss()
                }
            }
        }
        .confettiCannon(counter: $confettiNumber, num: 50, openingAngle: Angle(degrees: 0), closingAngle: Angle(degrees: 360), radius: 200)
        .alert("导入遇到问题", isPresented: $showingImportError) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(importErrorMessage)
        }
    }

    func presentImportError(_ message: String) {
        importErrorMessage = message
        showingImportError = true
    }

    func isFileImporterCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        let nsError = error as NSError
        return (nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError)
            || (nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled)
    }

    func csvReadErrorMessage(_ error: Error) -> String {
        if let csvError = error as? LedgerCSVError,
           case let .malformedCSV(_, characterOffset) = csvError {
            return "CSV 格式错误（第 \(characterOffset) 个字符附近），请检查引号、逗号和换行。"
        }
        return "无法解析 CSV 文件，请确认文件格式正确后重试。"
    }

    func userFacingImportError(_ error: Error) -> String {
        if let failure = error as? LedgerImportFailure {
            return failure.localizedDescription
        }
        let nsError = error as NSError
        if nsError.domain == "LedgerImport" {
            return nsError.localizedDescription
        }
        return "导入失败，原有账单没有被修改。请检查 CSV 内容和设备存储空间后重试。"
    }

    func validateDoubles(strings: [String]) -> Bool {
        strings.allSatisfy { value in
            guard let amount = Double(value.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
            return amount.isFinite
        }
    }

    func processCSV() {
        var parsedRows: [[String]]
        do {
            parsedRows = try LedgerCSV.decode(data)
        } catch {
            presentImportError(csvReadErrorMessage(error))
            return
        }

        guard !parsedRows.isEmpty else {
            presentImportError(LedgerImportFailure.emptyFile.localizedDescription)
            return
        }

        if let firstRow = parsedRows.first, isReasonableHeaderRow(firstRow) {
            parsedRows.removeFirst()
        }

        guard let firstRow = parsedRows.first else {
            presentImportError(LedgerImportFailure.emptyFile.localizedDescription)
            return
        }

        let columnCount = firstRow.count
        guard columnCount >= 4 else {
            presentImportError(LedgerImportFailure.tooFewColumns(columnCount).localizedDescription)
            return
        }

        if let mismatch = parsedRows.enumerated().first(where: { $0.element.count != columnCount }) {
            presentImportError(LedgerImportFailure.inconsistentColumns(
                row: mismatch.offset + 1,
                expected: columnCount,
                actual: mismatch.element.count
            ).localizedDescription)
            return
        }

        let holdingColumns = (0 ..< columnCount).map { columnIndex in
            parsedRows.map { $0[columnIndex] }
        }

        rows = parsedRows
        columns = holdingColumns
        displayedColumns = holdingColumns.map { $0.prefix(8).map { $0 } }
        numberOfRows = displayedColumns.first?.count ?? 0
        selectedColumns = []
        uniqueCategories = []
        hasStartedImport = false
        remainingColumns = Array(0 ..< columnCount)
        selectedColumn = remainingColumns.first ?? 0
        columnSelectionCompleted = false
        pageIndex = 0
        sampleDateString = ""
        dateFormatString = ""
        validDateFormatString = false

        withAnimation {
            progress = 2
        }
    }

    func importData() {
        processingState = .loading

        do {
            guard let columnCount = rows.first?.count, columnCount >= 4 else {
                throw LedgerImportFailure.tooFewColumns(rows.first?.count ?? 0)
            }
            guard rows.allSatisfy({ $0.count == columnCount }) else {
                let mismatch = rows.enumerated().first(where: { $0.element.count != columnCount })!
                throw LedgerImportFailure.inconsistentColumns(
                    row: mismatch.offset + 1,
                    expected: columnCount,
                    actual: mismatch.element.count
                )
            }
            guard
                selectedColumns.count == 4,
                Set(selectedColumns).count == 4,
                selectedColumns.allSatisfy({ $0 >= 0 && $0 < columnCount }),
                !dateFormatString.isEmpty
            else {
                throw LedgerImportFailure.invalidColumnSelection
            }

            let categoryColumnIndex = selectedColumns[0]
            let noteColumnIndex = selectedColumns[1]
            let dateColumnIndex = selectedColumns[2]
            let amountColumnIndex = selectedColumns[3]

            var categoryMappings: [String: LedgerCategoryMapping] = [:]
            for match in uniqueCategories {
                guard let category = match.category, !category.objectID.isTemporaryID else {
                    throw LedgerImportFailure.invalidCategoryMapping(match.excelValue)
                }
                guard category.income == match.income else {
                    throw LedgerImportFailure.invalidCategoryMapping(match.excelValue)
                }
                guard categoryMappings[match.excelValue] == nil else {
                    throw LedgerImportFailure.invalidCategoryMapping(match.excelValue)
                }
                categoryMappings[match.excelValue] = LedgerCategoryMapping(
                    objectID: category.objectID,
                    income: category.income
                )
            }

            var importCalendar = Calendar(identifier: .gregorian)
            importCalendar.locale = Locale(identifier: "en_US_POSIX")
            importCalendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            let dateFormatter = makeImportDateFormatter(dateFormatString)
            var validatedRows: [ValidatedLedgerRow] = []

            for (index, row) in rows.enumerated() {
                let rowNumber = index + 1
                let categoryName = row[categoryColumnIndex]
                guard let mapping = categoryMappings[categoryName] else {
                    throw LedgerImportFailure.unmappedCategory(row: rowNumber, name: categoryName)
                }

                let rawDate = row[dateColumnIndex].trimmingCharacters(in: .whitespacesAndNewlines)
                guard
                    let transactionDate = dateFormatter.date(from: rawDate),
                    dateFormatter.string(from: transactionDate) == rawDate
                else {
                    throw LedgerImportFailure.invalidDate(row: rowNumber, value: rawDate)
                }
                guard let monthStart = importCalendar.dateInterval(of: .month, for: transactionDate)?.start else {
                    throw LedgerImportFailure.invalidMonth(row: rowNumber)
                }

                let rawAmount = row[amountColumnIndex].trimmingCharacters(in: .whitespacesAndNewlines)
                guard let parsedAmount = Double(rawAmount), parsedAmount.isFinite else {
                    throw LedgerImportFailure.invalidAmount(row: rowNumber, value: rawAmount)
                }

                let rawNote = row[noteColumnIndex]
                let note = rawNote

                validatedRows.append(ValidatedLedgerRow(
                    note: note,
                    categoryName: categoryName,
                    income: mapping.income,
                    amount: abs(parsedAmount),
                    date: transactionDate,
                    day: importCalendar.startOfDay(for: transactionDate),
                    month: monthStart
                ))
            }

            let parentContext = dataController.container.viewContext
            guard !parentContext.hasChanges else {
                throw NSError(domain: "LedgerImport", code: 2, userInfo: [NSLocalizedDescriptionKey: "请先保存或取消其他编辑，再导入账单。"])
            }
            let childContext = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
            childContext.parent = parentContext

            do {
                var categoriesInChild: [String: Category] = [:]
                for (name, mapping) in categoryMappings {
                    guard
                        let category = try childContext.existingObject(with: mapping.objectID) as? Category,
                        category.income == mapping.income
                    else {
                        throw LedgerImportFailure.unavailableCategory(name)
                    }
                    categoriesInChild[name] = category
                }

                for row in validatedRows {
                    guard let category = categoriesInChild[row.categoryName] else {
                        throw LedgerImportFailure.unavailableCategory(row.categoryName)
                    }
                    let transaction = Transaction(context: childContext)
                    transaction.note = row.note
                    transaction.category = category
                    transaction.income = row.income
                    transaction.amount = row.amount
                    transaction.date = row.date
                    transaction.day = row.day
                    transaction.month = row.month
                    transaction.id = UUID()
                    transaction.onceRecurring = false
                    transaction.recurringType = 0
                    transaction.recurringCoefficient = 1
                }

                try childContext.save()
                do {
                    try parentContext.save()
                    dataController.saveError = nil
                    WidgetCenter.shared.reloadAllTimelines()
                } catch {
                    childContext.rollback()
                    parentContext.rollback()
                    dataController.saveError = nil
                    throw error
                }
            } catch {
                childContext.rollback()
                throw error
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                withAnimation {
                    processingState = .success
                    confettiNumber += 1
                }
            }
        } catch {
            errorMessage = userFacingImportError(error)
            processingState = .error
        }
    }

    func deduceDateFormat(from dateString: String) -> String? {
        let dateFormats = ["yyyy-MM-dd HH:mm:ss.SSS Z", "yyyy-MM-dd", "dd-MM-yyyy", "MM-dd-yyyy",
                           "yyyy/MM/dd", "dd/MM/yyyy", "MM/dd/yyyy",
                           "yyyyMMdd", "ddMMyyyy", "MMddyyyy", "yyyy-MM-dd HH:mm:ss Z",
                           "dd/MM/yyyy HH:mm:ss"]
        for dateFormat in dateFormats {
            let dateFormatter = makeImportDateFormatter(dateFormat)
            let sample = dateString.trimmingCharacters(in: .whitespacesAndNewlines)
            if let date = dateFormatter.date(from: sample), dateFormatter.string(from: date) == sample {
                return dateFormat
            }
        }

        return nil
    }

    func makeImportDateFormatter(_ format: String) -> DateFormatter {
        let locale = Locale(identifier: "en_US_POSIX")
        let timeZone = TimeZone(identifier: "Asia/Shanghai")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        calendar.timeZone = timeZone

        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.isLenient = false
        formatter.dateFormat = format
        return formatter
    }

    func isReasonableHeaderRow(_ row: [String]) -> Bool {
        let labels = ["amount", "金额", "date", "日期", "时间", "category", "类别", "分类", "note", "备注", "说明", "摘要"]
        let matchingColumns = row.filter { value in
            let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return labels.contains(where: { normalized.contains($0.lowercased()) })
        }
        return matchingColumns.count >= 2
    }

    func makeAttributedString() -> AttributedString {
        var string = AttributedString("日期格式说明")
        string.foregroundColor = Color.PrimaryText
        string.link = URL(string: "https://pro.arcgis.com/en/pro-app/latest/help/mapping/time/convert-string-or-numeric-time-values-into-data-format.htm")
        string.underlineColor = UIColor(Color.PrimaryText)
        string.underlineStyle = .single

        return string
    }

    @ViewBuilder
    func PointerView(number: Int, text: String) -> some View {
        HStack(alignment: .top, spacing: 15) {
            ZStack {
                Circle()
                    .fill(Color.SecondaryBackground)

                Text("\(number)")
                    .font(.system(.body, design: .rounded).weight(.bold))

//                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundColor(Color.SubtitleText)
            }
            .frame(width: 25, height: 25)

            Text(text)
                .font(.system(.body, design: .rounded).weight(.medium))

//                .font(.system(size: 17, weight: .medium, design: .rounded))
                .foregroundColor(Color.PrimaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ActivityViewController: UIViewControllerRepresentable {
    var activityItems: [Any]
    var applicationActivities: [UIActivity]?

    func makeUIViewController(context _: UIViewControllerRepresentableContext<ActivityViewController>) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: activityItems, applicationActivities: applicationActivities)
        return controller
    }

    func updateUIViewController(_: UIActivityViewController, context _: UIViewControllerRepresentableContext<ActivityViewController>) {}
}

struct MatchCategoryStepperView: View {
    @Binding var category: Category?
    @Binding var pageIndex: Int
    var categories: [Category]
    var maxIndex: Int
//
//    @Environment(\.dynamicTypeSize) var dynamicTypeSize
//
//    var fontSize: CGFloat {
//        switch dynamicTypeSize {
//        case .xSmall:
//            return 14
//        case .small:
//            return 15
//        case .medium:
//            return 16
//        case .large:
//            return 17
//        case .xLarge:
//            return 19
//        case .xxLarge:
//            return 21
//        case .xxxLarge:
//            return 23
//        default:
//            return 23
//        }
//    }

    var body: some View {
        VStack {
            if categories.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "tray.full.fill")
                        .font(.system(.title, design: .rounded))

//                        .font(.system(size: 28, weight: .regular, design: .rounded))
                        .foregroundColor(Color.SubtitleText.opacity(0.7))
                        .padding(.top, 20)

                    Text("没有可选的\n分类了。")
                        .font(.system(.callout, design: .rounded).weight(.medium))

//                        .font(.system(size: 16, weight: .medium, design: .rounded))
                        .multilineTextAlignment(.center)
                        .foregroundColor(Color.SubtitleText.opacity(0.7))
                        .padding(.bottom, 20)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 8) {
                        ForEach(getRows(), id: \.self) { rows in

                            HStack(spacing: 8) {
                                ForEach(rows) { row in

                                    // Row View....
                                    RowView(categoryInput: row)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(15)
        .frame(height: 250)
        .background(Color.Outline.opacity(0.3), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(Color.Outline, lineWidth: 2)
        }
//        .background(Color.PrimaryBackground, in: )
    }

    func getRows() -> [[Category]] {
        var rows: [[Category]] = []
        var currentRow: [Category] = []

        var totalWidth: CGFloat = 0

        let screenWidth: CGFloat = UIScreen.main.bounds.width - 80

        categories.forEach { category in

            let roundedFont = UIFont.rounded(ofSize: UIFont.textStyleSize(.body), weight: .semibold)

            let attributes = [NSAttributedString.Key.font: roundedFont]

            let size = (category.fullName as NSString).size(withAttributes: attributes)

            totalWidth += (size.width + 10 + 10 + 8)

            if totalWidth > screenWidth {
                totalWidth = (!currentRow.isEmpty || rows.isEmpty ? (size.width + 10 + 10 + 8) : 0)

                rows.append(currentRow)
                currentRow.removeAll()
                currentRow.append(category)

            } else {
                currentRow.append(category)
            }
        }

        // Safe check...
        // if having any value storing it in rows...
        if !currentRow.isEmpty {
            rows.append(currentRow)
            currentRow.removeAll()
        }

        return rows
    }

    @ViewBuilder
    func RowView(categoryInput: Category) -> some View {
        Button {
            withAnimation {
                category = categoryInput
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                withAnimation {
                    // remember to check for cap
                    if pageIndex < maxIndex - 1 {
                        pageIndex += 1
                    }
                }
            }

        } label: {
            HStack(spacing: 5) {
                Text(categoryInput.wrappedEmoji)
                    .font(.system(.footnote, design: .rounded))

//                    .font(.system(size: 13))
                Text(categoryInput.wrappedName)
                    .font(.system(.body, design: .rounded).weight(.semibold))

//                    .font(.system(size: 17, weight: .semibold, design: .rounded))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundColor(category == categoryInput ? Color(hex: categoryInput.wrappedColour) : Color.PrimaryText)
            .background(category == categoryInput ? Color(hex: categoryInput.wrappedColour).opacity(0.35) : Color.PrimaryBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                if category != categoryInput {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.Outline,
                                      style: StrokeStyle(lineWidth: 1.5))
                }
            }
//            .opacity(category == nil ? 1 : (category == categoryInput ? 1 : 0.4))
        }
        .buttonStyle(BouncyButton(duration: 0.2, scale: 0.8))
    }

    init(category: Binding<Category?>?, categories: [Category], pageIndex: Binding<Int>, maxIndex: Int) {
        _category = category ?? Binding.constant(nil)
        _pageIndex = pageIndex
        self.categories = categories
        self.maxIndex = maxIndex
    }
}

struct RoundedCorner: Shape {
    var radius: CGFloat = .infinity
    var corners: UIRectCorner = .allCorners

    func path(in rect: CGRect) -> Path {
        let path = UIBezierPath(roundedRect: rect, byRoundingCorners: corners, cornerRadii: CGSize(width: radius, height: radius))
        return Path(path.cgPath)
    }
}
