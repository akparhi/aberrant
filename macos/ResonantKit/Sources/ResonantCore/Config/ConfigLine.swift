import Foundation

/// One `key = value` entry of a Ghostty-syntax config file, read the way the core's `LineIterator` reads it, so a
/// line number here names the same line as the core's diagnostics.
struct ConfigLine: Equatable {
    let line: Int
    let key: String
    /// Nil when the line has no `=`.
    let value: String?

    static func parse(_ text: String) -> [ConfigLine] {
        let body = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        var entries: [ConfigLine] = []
        for (index, raw) in body.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" }).enumerated() {
            let entry = raw.trimming(" \t\r")
            guard !entry.isEmpty, !entry.hasPrefix("#") else { continue }
            guard let equals = entry.firstIndex(of: "=") else {
                entries.append(ConfigLine(line: index + 1, key: entry, value: nil))
                continue
            }
            var value = entry[entry.index(after: equals)...].trimming(" \t")
            if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
                value = String(value.dropFirst().dropLast())
            }
            entries.append(ConfigLine(line: index + 1, key: entry[..<equals].trimming(" \t"), value: value))
        }
        return entries
    }
}

/// A struct value in the core's `parseAutoStruct` shape: `field:value` pairs split at commas outside double quotes.
/// A double-quoted value decodes `\"`, `\\`, `\n`, `\r`, `\t` and `\'`.
enum StructValue {
    static func fields(_ value: String) throws -> [(name: String, value: String)] {
        try split(value).map { field throws in
            guard let colon = field.firstIndex(of: ":") else { throw Malformed("expected field:value in \(field.debugDescription)") }
            let raw = field[field.index(after: colon)...].trimming(" \t")
            let decoded = raw.count >= 2 && raw.hasPrefix("\"") && raw.hasSuffix("\"")
                ? try unquote(raw.dropFirst().dropLast())
                : raw
            return (field[..<colon].trimming(" \t"), decoded)
        }
    }

    /// Quotes a field value so `fields` reads it back unchanged.
    static func quote(_ value: String) -> String {
        var quoted = "\""
        for character in value {
            switch character {
            case "\"": quoted += "\\\""
            case "\\": quoted += "\\\\"
            case "\n": quoted += "\\n"
            case "\r": quoted += "\\r"
            case "\t": quoted += "\\t"
            default: quoted.append(character)
            }
        }
        return quoted + "\""
    }

    private static func split(_ value: String) throws -> [Substring] {
        var fields: [Substring] = []
        var start = value.startIndex
        var index = value.startIndex
        var quoted = false
        while index < value.endIndex {
            switch value[index] {
            case "\\":
                index = value.index(after: index)
                guard index < value.endIndex else { throw Malformed("unfinished escape") }
            case "\"":
                quoted.toggle()
            case "," where !quoted:
                fields.append(value[start..<index])
                start = value.index(after: index)
            default:
                break
            }
            index = value.index(after: index)
        }
        guard !quoted else { throw Malformed("unclosed quote") }
        if start < value.endIndex { fields.append(value[start...]) }
        return fields
    }

    private static let escapes: [Character: Character] = ["\"": "\"", "\\": "\\", "'": "'", "n": "\n", "r": "\r", "t": "\t"]

    private static func unquote(_ body: Substring) throws -> String {
        var result = ""
        var escaping = false
        for character in body {
            if escaping {
                guard let decoded = escapes[character] else { throw Malformed("unsupported escape \\\(character)") }
                result.append(decoded)
                escaping = false
            } else if character == "\\" {
                escaping = true
            } else {
                result.append(character)
            }
        }
        return result
    }
}

private extension StringProtocol {
    func trimming(_ characters: String) -> String {
        let set = Set(characters)
        return String(drop { set.contains($0) }.reversed().drop { set.contains($0) }.reversed())
    }
}
