import Foundation

/// Minimal zero-dependency YAML subset parser and formatter for Cairn frontmatter, `Cairn.yaml`, and `Queue.yaml`.
public enum YAMLSubset {
    public enum Node: Equatable {
        case null
        case scalar(String)
        case list([Node])
        case map([(String, Node)])

        public static func == (lhs: Node, rhs: Node) -> Bool {
            switch (lhs, rhs) {
            case (.null, .null): return true
            case let (.scalar(a), .scalar(b)): return a == b
            case let (.list(a), .list(b)): return a == b
            case let (.map(a), .map(b)):
                return a.count == b.count && zip(a, b).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
            default: return false
            }
        }

        public var stringValue: String? {
            switch self {
            case .scalar(let s): s
            case .null, .list, .map: nil
            }
        }

        public var mapEntries: [(String, Node)]? {
            if case .map(let entries) = self { return entries }
            return nil
        }

        public var listItems: [Node]? {
            if case .list(let items) = self { return items }
            return nil
        }

        public subscript(key: String) -> Node? {
            mapEntries?.first { $0.0 == key }?.1
        }
    }

    public struct TopLevelEntry {
        public var key: String
        public var inlineValue: String
        public var continuationLines: [String]
        public var rawLines: [String]
    }

    /// Splits a top-level mapping into ordered entries while preserving raw lines for unknown keys.
    public static func splitTopLevelEntries(_ lines: [String]) -> [TopLevelEntry] {
        var entries: [TopLevelEntry] = []
        for line in lines {
            if isTopLevelKeyLine(line), let colon = line.firstIndex(of: ":") {
                let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
                let afterColon = String(line[line.index(after: colon)...])
                entries.append(TopLevelEntry(
                    key: key,
                    inlineValue: stripComment(afterColon).trimmingCharacters(in: .whitespaces),
                    continuationLines: [],
                    rawLines: [line]
                ))
            } else if !entries.isEmpty {
                entries[entries.count - 1].continuationLines.append(line)
                entries[entries.count - 1].rawLines.append(line)
            }
        }
        for i in entries.indices {
            while entries[i].rawLines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true,
                  entries[i].rawLines.count > 1 {
                entries[i].rawLines.removeLast()
            }
        }
        return entries
    }

    private static func isTopLevelKeyLine(_ line: String) -> Bool {
        guard let first = line.first else { return false }
        guard first != " ", first != "\t", first != "-", first != "#" else { return false }
        guard let colon = line.firstIndex(of: ":") else { return false }
        let key = line[..<colon].trimmingCharacters(in: .whitespaces)
        return !key.isEmpty
    }

    /// Parses one top-level entry's inline value + continuation lines into a `Node`.
    public static func parseEntry(_ entry: TopLevelEntry) throws -> Node {
        if !entry.inlineValue.isEmpty {
            return try parseInlineValue(entry.inlineValue)
        }
        let nonBlank = entry.continuationLines.filter { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            return !t.isEmpty && !t.hasPrefix("#")
        }
        guard !nonBlank.isEmpty else { return .null }
        return try parseBlock(nonBlank)
    }

    /// Parses a root-level block (sequence or mapping) such as `Cairn.yaml` or `Queue.yaml`.
    public static func parseDocument(_ text: String) throws -> Node {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n").filter { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            return !t.isEmpty && !t.hasPrefix("#")
        }
        guard !lines.isEmpty else { return .null }
        let firstTrimmed = lines[0].trimmingCharacters(in: .whitespaces)
        if firstTrimmed.hasPrefix("[") || firstTrimmed.hasPrefix("{") {
            return try parseInlineValue(lines.joined(separator: " "))
        }
        return try parseBlock(lines)
    }

    // MARK: - Block Parsing

    private static func indentCount(_ line: String) -> Int {
        line.prefix(while: { $0 == " " }).count
    }

    private static func parseBlock(_ lines: [String]) throws -> Node {
        guard let first = lines.first else { return .null }
        let baseIndent = indentCount(first)
        let firstContent = String(first.dropFirst(baseIndent))
        if firstContent == "-" || firstContent.hasPrefix("- ") {
            return try parseBlockList(lines, baseIndent: baseIndent)
        }
        return try parseBlockMap(lines, baseIndent: baseIndent)
    }

    private static func parseBlockList(_ lines: [String], baseIndent: Int) throws -> Node {
        var items: [Node] = []
        var idx = 0
        while idx < lines.count {
            let line = lines[idx]
            let indent = indentCount(line)
            guard indent == baseIndent else {
                throw FrontmatterError.invalidValue(field: "yaml", value: line)
            }
            let content = String(line.dropFirst(baseIndent))
            guard content == "-" || content.hasPrefix("- ") else {
                throw FrontmatterError.invalidValue(field: "yaml", value: line)
            }
            let afterDash = content == "-" ? "" : String(content.dropFirst(2))
            let afterDashStripped = stripComment(afterDash).trimmingCharacters(in: .whitespaces)

            // Collect indented continuation lines belonging to this list item
            let childIndent = baseIndent + 2
            var childLines: [String] = []
            var nextIdx = idx + 1
            while nextIdx < lines.count {
                let nextLine = lines[nextIdx]
                if indentCount(nextLine) > baseIndent {
                    childLines.append(nextLine)
                    nextIdx += 1
                } else {
                    break
                }
            }

            if !childLines.isEmpty {
                // Multi-line map item like `- start: 2026-11-20` + indented keys
                if !afterDashStripped.isEmpty {
                    let prefix = String(repeating: " ", count: childIndent) + afterDash
                    items.append(try parseBlock([prefix] + childLines))
                } else {
                    items.append(try parseBlock(childLines))
                }
            } else if afterDashStripped.isEmpty {
                items.append(.null)
            } else if let colon = findUnquotedKeyColon(in: afterDashStripped) {
                // Single-line map item inside block list: `- key: value`
                let key = String(afterDashStripped[..<colon]).trimmingCharacters(in: .whitespaces)
                let valStr = String(afterDashStripped[afterDashStripped.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                let valNode = valStr.isEmpty ? Node.null : try parseInlineValue(valStr)
                items.append(.map([(key, valNode)]))
            } else {
                items.append(try parseInlineValue(afterDashStripped))
            }
            idx = nextIdx
        }
        return .list(items)
    }

    private static func parseBlockMap(_ lines: [String], baseIndent: Int) throws -> Node {
        var entries: [(String, Node)] = []
        var idx = 0
        while idx < lines.count {
            let line = lines[idx]
            let indent = indentCount(line)
            guard indent == baseIndent else {
                throw FrontmatterError.invalidValue(field: "yaml", value: line)
            }
            let content = String(line.dropFirst(baseIndent))
            guard let colon = findUnquotedKeyColon(in: content) else {
                throw FrontmatterError.invalidValue(field: "yaml", value: line)
            }
            let rawKey = String(content[..<colon]).trimmingCharacters(in: .whitespaces)
            let key = try parseScalar(rawKey)
            let rawAfter = String(content[content.index(after: colon)...])
            let inlineVal = stripComment(rawAfter).trimmingCharacters(in: .whitespaces)

            var childLines: [String] = []
            var nextIdx = idx + 1
            while nextIdx < lines.count {
                let nextLine = lines[nextIdx]
                let nextIndent = indentCount(nextLine)
                let nextTrimmed = nextLine.trimmingCharacters(in: .whitespaces)
                if nextIndent > baseIndent || (nextIndent == baseIndent && (nextTrimmed == "-" || nextTrimmed.hasPrefix("- "))) {
                    childLines.append(nextLine)
                    nextIdx += 1
                } else {
                    break
                }
            }

            if !inlineVal.isEmpty {
                entries.append((key, try parseInlineValue(inlineVal)))
            } else if !childLines.isEmpty {
                entries.append((key, try parseBlock(childLines)))
            } else {
                entries.append((key, .null))
            }
            idx = nextIdx
        }
        return .map(entries)
    }

    // MARK: - Inline / Flow Parsing

    static func parseInlineValue(_ raw: String) throws -> Node {
        let s = stripComment(raw).trimmingCharacters(in: .whitespaces)
        if s.isEmpty || s == "null" || s == "~" {
            return .null
        }
        if s.hasPrefix("[") {
            return try parseFlowList(s)
        }
        if s.hasPrefix("{") {
            return try parseFlowMap(s)
        }
        return .scalar(try parseScalar(s))
    }

    private static func parseFlowList(_ raw: String) throws -> Node {
        guard raw.hasPrefix("["), raw.hasSuffix("]") else {
            throw FrontmatterError.invalidValue(field: "yaml", value: raw)
        }
        let inner = String(raw.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        if inner.isEmpty { return .list([]) }
        let parts = try splitTopLevelFlow(inner, delimiter: ",")
        return .list(try parts.map { try parseInlineValue($0) })
    }

    private static func parseFlowMap(_ raw: String) throws -> Node {
        guard raw.hasPrefix("{"), raw.hasSuffix("}") else {
            throw FrontmatterError.invalidValue(field: "yaml", value: raw)
        }
        let inner = String(raw.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        if inner.isEmpty { return .map([]) }
        let parts = try splitTopLevelFlow(inner, delimiter: ",")
        var entries: [(String, Node)] = []
        for part in parts {
            guard let colon = findUnquotedKeyColon(in: part) else {
                throw FrontmatterError.invalidValue(field: "yaml", value: part)
            }
            let rawKey = String(part[..<colon]).trimmingCharacters(in: .whitespaces)
            let key = try parseScalar(rawKey)
            let valRaw = String(part[part.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            entries.append((key, try parseInlineValue(valRaw)))
        }
        return .map(entries)
    }

    private static func splitTopLevelFlow(_ s: String, delimiter: Character) throws -> [String] {
        var result: [String] = []
        var current = ""
        var braceDepth = 0
        var bracketDepth = 0
        var inDouble = false
        var inSingle = false
        var escaped = false

        for ch in s {
            if inDouble {
                current.append(ch)
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inDouble = false
                }
                continue
            }
            if inSingle {
                current.append(ch)
                if ch == "'" {
                    inSingle = false
                }
                continue
            }
            switch ch {
            case "\"":
                inDouble = true
                current.append(ch)
            case "'":
                inSingle = true
                current.append(ch)
            case "{":
                braceDepth += 1
                current.append(ch)
            case "}":
                braceDepth -= 1
                if braceDepth < 0 { throw FrontmatterError.invalidValue(field: "yaml", value: s) }
                current.append(ch)
            case "[":
                bracketDepth += 1
                current.append(ch)
            case "]":
                bracketDepth -= 1
                if bracketDepth < 0 { throw FrontmatterError.invalidValue(field: "yaml", value: s) }
                current.append(ch)
            case delimiter where braceDepth == 0 && bracketDepth == 0:
                let trimmed = current.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { result.append(trimmed) }
                current = ""
            default:
                current.append(ch)
            }
        }
        if braceDepth != 0 || bracketDepth != 0 || inDouble {
            throw FrontmatterError.invalidValue(field: "yaml", value: s)
        }
        let tail = current.trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty { result.append(tail) }
        return result
    }

    private static func findUnquotedKeyColon(in s: String) -> String.Index? {
        var inDouble = false
        var inSingle = false
        var escaped = false
        var idx = s.startIndex
        while idx < s.endIndex {
            let ch = s[idx]
            if inDouble {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inDouble = false }
            } else if inSingle {
                if ch == "'" { inSingle = false }
            } else {
                if ch == "\"" { inDouble = true }
                else if ch == "'" { inSingle = true }
                else if ch == "{" || ch == "[" { return nil }
                else if ch == ":" {
                    let next = s.index(after: idx)
                    if next == s.endIndex || s[next] == " " || s[next] == "\t" {
                        return idx
                    }
                }
            }
            idx = s.index(after: idx)
        }
        return nil
    }

    static func stripComment(_ raw: String) -> String {
        var inDouble = false
        var inSingle = false
        var escaped = false
        var braceDepth = 0
        var bracketDepth = 0
        var prevWasSpace = true
        var idx = raw.startIndex

        while idx < raw.endIndex {
            let ch = raw[idx]
            if inDouble {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inDouble = false }
            } else if inSingle {
                if ch == "'" { inSingle = false }
            } else {
                switch ch {
                case "\"": inDouble = true
                case "'": inSingle = true
                case "{": braceDepth += 1
                case "}": braceDepth = max(0, braceDepth - 1)
                case "[": bracketDepth += 1
                case "]": bracketDepth = max(0, bracketDepth - 1)
                case "#" where prevWasSpace && braceDepth == 0 && bracketDepth == 0:
                    return String(raw[..<idx])
                default: break
                }
            }
            prevWasSpace = (ch == " " || ch == "\t")
            idx = raw.index(after: idx)
        }
        return raw
    }

    // MARK: - Scalars

    static func parseScalar(_ raw: String) throws -> String {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("\"") {
            guard let (value, rest) = readDoubleQuoted(s),
                  rest.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw FrontmatterError.invalidValue(field: "yaml", value: raw)
            }
            return value
        }
        if s.hasPrefix("'") {
            guard s.hasSuffix("'"), s.count >= 2 else {
                throw FrontmatterError.invalidValue(field: "yaml", value: raw)
            }
            return String(s.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        return s
    }

    static func readDoubleQuoted(_ s: String) -> (String, Substring)? {
        var out = ""
        let scalars = Array(s.unicodeScalars.dropFirst())
        var idx = 0
        while idx < scalars.count {
            let c = scalars[idx]
            idx += 1
            if c == "\"" {
                let rest = String(String.UnicodeScalarView(scalars[idx...]))
                return (out, Substring(rest))
            }
            if c == "\\", idx < scalars.count {
                let e = scalars[idx]; idx += 1
                switch e {
                case "n": out += "\n"
                case "r": out += "\r"
                case "t": out += "\t"
                case "\"": out += "\""
                case "\\": out += "\\"
                case "/": out += "/"
                case "u":
                    guard idx + 4 <= scalars.count,
                          let v = UInt32(String(String.UnicodeScalarView(scalars[idx..<idx + 4])), radix: 16),
                          let u = Unicode.Scalar(v) else { return nil }
                    out.unicodeScalars.append(u); idx += 4
                default:
                    out += "\\"
                    out.unicodeScalars.append(e)
                }
            } else {
                out.unicodeScalars.append(c)
            }
        }
        return nil
    }

    // MARK: - Formatting

    public static func formatScalar(_ s: String, quoteNumericStrings: Bool = false) -> String {
        if needsQuoting(s, quoteNumericStrings: quoteNumericStrings) {
            return quote(s)
        }
        return s
    }

    public static func quote(_ s: String) -> String {
        var out = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if u.value < 0x20 || u.value == 0x7f {
                    out += String(format: "\\u%04X", u.value)
                } else {
                    out.unicodeScalars.append(u)
                }
            }
        }
        return out + "\""
    }

    private static func needsQuoting(_ s: String, quoteNumericStrings: Bool) -> Bool {
        if s.isEmpty { return true }
        if s.first == " " || s.last == " " || s.first == "\t" || s.last == "\t" { return true }
        let lower = s.lowercased()
        if lower == "true" || lower == "false" || lower == "null" || lower == "~" || lower == "yes" || lower == "no" {
            return true
        }
        if quoteNumericStrings, Int(s) != nil || Double(s) != nil {
            return true
        }
        let forbiddenLeading: Set<Character> = ["-", "[", "]", "{", "}", "&", "*", "!", "|", ">", "'", "\"", "%", "@", "`", "#", "?"]
        if let first = s.first, forbiddenLeading.contains(first) { return true }
        if s.contains(": ") || s.hasSuffix(":") || s.contains(" #") || s.contains("\n") || s.contains("\r") || s.contains("\t") {
            return true
        }
        if s.contains("\"") || s.contains("\\") { return true }
        // Flow syntax characters could confuse flow collections if unquoted inside flow maps/lists
        if s.contains(",") || s.contains("{") || s.contains("}") || s.contains("[") || s.contains("]") {
            return true
        }
        return false
    }
}
