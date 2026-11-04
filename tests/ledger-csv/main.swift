import Foundation

private enum TestFailure: Error, CustomStringConvertible {
    case assertion(String)

    var description: String {
        switch self {
        case .assertion(let message): return message
        }
    }
}

private func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ label: String) throws {
    guard actual == expected else {
        throw TestFailure.assertion("\(label): expected \(expected), received \(actual)")
    }
}

private func expectMalformed(_ text: String, label: String) throws {
    do {
        _ = try LedgerCSV.decode(text)
        throw TestFailure.assertion("\(label): expected a malformed CSV error")
    } catch is LedgerCSVError {
        // Expected.
    }
}

private func runLedgerCSVTests() throws {
    let rows = [
        ["日期", "分类", "备注", "金额"],
        ["2025-01-02", "餐饮", "咖啡, 早餐", "12.50"],
        ["2025-01-03", "其他", "他说 \"你好\"", "0"],
        ["2025-01-04", "杂项", "第一行\r\n第二行, 含逗号", "8.00"],
        ["2025-01-05", "", "", ""],
        ["2025-01-06", "文本", "\n开头与结尾\n", "1.00"]
    ]

    let encoded = LedgerCSV.encode(rows: rows)
    try expectEqual(encoded.first, "\u{FEFF}", "encoder BOM")
    try expectEqual(encoded.contains("\r\n"), true, "CRLF record separator")
    try expectEqual(try LedgerCSV.decode(encoded), rows, "export then import preserves every field")

    let inputWithBOM = "\u{FEFF}a,b\r\n1,2"
    try expectEqual(try LedgerCSV.decode(inputWithBOM), [["a", "b"], ["1", "2"]], "leading BOM is handled")

    let emptyFields = try LedgerCSV.decode("a,,c\r\n,\"\",\r\n")
    try expectEqual(emptyFields, [["a", "", "c"], ["", "", ""]], "empty fields and trailing CRLF")

    let lfRecords = try LedgerCSV.decode("甲,乙\n一,二\n")
    try expectEqual(lfRecords, [["甲", "乙"], ["一", "二"]], "LF record separators")

    try expectMalformed("a,\"未闭合", label: "unclosed quote")
    try expectMalformed("a\"b,c", label: "quote in unquoted field")
    try expectMalformed("\"a\"x,b", label: "characters after closing quote")
    try expectMalformed("a\rb", label: "bare carriage return")

    print("PASS: 8 LedgerCSV scenarios")
}

try runLedgerCSVTests()
