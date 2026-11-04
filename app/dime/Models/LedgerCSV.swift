import Foundation

public enum LedgerCSVError: Error, Equatable, LocalizedError {
    case malformedCSV(reason: String, characterOffset: Int)

    public var errorDescription: String? {
        switch self {
        case let .malformedCSV(reason, characterOffset):
            return "Invalid CSV at character \(characterOffset): \(reason)"
        }
    }
}

/// Small RFC 4180 reader/writer for ledger imports and exports.
public enum LedgerCSV {
    /// Writes UTF-8-friendly CSV with a BOM and CRLF record separators.
    public static func encode(rows: [[String]]) -> String {
        let records = rows.map { row in
            row.map(encodeField).joined(separator: ",")
        }
        return "\u{FEFF}" + records.joined(separator: "\r\n")
    }

    /// Reads comma-separated records, including quoted delimiters and embedded newlines.
    /// A single leading UTF-8 BOM is removed from the first field.
    public static func decode(_ text: String) throws -> [[String]] {
        var characters = Array(text.unicodeScalars)
        if characters.first == "\u{FEFF}" {
            characters.removeFirst()
        }
        guard !characters.isEmpty else { return [] }

        enum State {
            case fieldStart
            case unquoted
            case quoted
            case afterQuote
        }

        var state = State.fieldStart
        var result: [[String]] = []
        var row: [String] = []
        var field = ""
        var hasPendingRecord = false
        var index = 0

        while index < characters.count {
            let character = characters[index]

            switch state {
            case .fieldStart:
                if character == "," {
                    row.append("")
                    hasPendingRecord = true
                    index += 1
                } else if character == "\"" {
                    state = .quoted
                    hasPendingRecord = true
                    index += 1
                } else if character == "\r" {
                    try requireCRLF(characters, at: index)
                    row.append("")
                    result.append(row)
                    row = []
                    field = ""
                    hasPendingRecord = false
                    index += 2
                } else if character == "\n" {
                    row.append("")
                    result.append(row)
                    row = []
                    field = ""
                    hasPendingRecord = false
                    index += 1
                } else {
                    field.append(String(character))
                    state = .unquoted
                    hasPendingRecord = true
                    index += 1
                }

            case .unquoted:
                if character == "," {
                    row.append(field)
                    field = ""
                    state = .fieldStart
                    hasPendingRecord = true
                    index += 1
                } else if character == "\"" {
                    throw malformed("a quote may only start a quoted field", at: index)
                } else if character == "\r" {
                    try requireCRLF(characters, at: index)
                    row.append(field)
                    result.append(row)
                    row = []
                    field = ""
                    state = .fieldStart
                    hasPendingRecord = false
                    index += 2
                } else if character == "\n" {
                    row.append(field)
                    result.append(row)
                    row = []
                    field = ""
                    state = .fieldStart
                    hasPendingRecord = false
                    index += 1
                } else {
                    field.append(String(character))
                    index += 1
                }

            case .quoted:
                if character == "\"" {
                    if index + 1 < characters.count, characters[index + 1] == "\"" {
                        field.append("\"")
                        index += 2
                    } else {
                        state = .afterQuote
                        index += 1
                    }
                } else {
                    // Keep CRLF (and any other embedded newline) exactly as it appeared.
                    field.append(String(character))
                    index += 1
                }

            case .afterQuote:
                if character == "," {
                    row.append(field)
                    field = ""
                    state = .fieldStart
                    hasPendingRecord = true
                    index += 1
                } else if character == "\r" {
                    try requireCRLF(characters, at: index)
                    row.append(field)
                    result.append(row)
                    row = []
                    field = ""
                    state = .fieldStart
                    hasPendingRecord = false
                    index += 2
                } else if character == "\n" {
                    row.append(field)
                    result.append(row)
                    row = []
                    field = ""
                    state = .fieldStart
                    hasPendingRecord = false
                    index += 1
                } else {
                    throw malformed("unexpected character after a closing quote", at: index)
                }
            }
        }

        if state == .quoted {
            throw malformed("quoted field is not closed", at: characters.count)
        }

        if hasPendingRecord {
            row.append(field)
            result.append(row)
        }

        return result
    }

    private static func encodeField(_ field: String) -> String {
        let scalars = field.unicodeScalars
        let needsQuotes = scalars.isEmpty || scalars.contains {
            $0 == "," || $0 == "\"" || $0 == "\r" || $0 == "\n"
        }
        guard needsQuotes else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func requireCRLF(_ characters: [Unicode.Scalar], at index: Int) throws {
        guard index + 1 < characters.count, characters[index + 1] == "\n" else {
            throw malformed("carriage return must be followed by line feed", at: index)
        }
    }

    private static func malformed(_ reason: String, at index: Int) -> LedgerCSVError {
        .malformedCSV(reason: reason, characterOffset: index)
    }
}
