import Foundation

/// A pragmatic YAML subset: mappings, sequences, nesting, scalars, comments
/// and block scalars (`|` / `>`). Anchors, aliases, tags and flow collections
/// are intentionally unsupported — the tool says so in its UI.
enum YAML {
    enum Failure: LocalizedError {
        case invalid(String, Int)

        var errorDescription: String? {
            switch self {
            case let .invalid(message, line):
                return "第 \(line) 行：\(message)"
            }
        }
    }

    // MARK: Parsing

    private struct Line {
        var indent: Int
        var content: String
        var number: Int
    }

    static func parse(_ text: String) throws -> JSONValue {
        let lines = prepare(text)
        guard !lines.isEmpty else { return .object([]) }

        var index = 0
        let value = try parseNode(lines, &index, indent: lines[0].indent)
        if index < lines.count {
            throw Failure.invalid("缩进不一致", lines[index].number)
        }
        return value
    }

    private static func prepare(_ text: String) -> [Line] {
        var result: [Line] = []

        for (offset, raw) in text.components(separatedBy: "\n").enumerated() {
            let number = offset + 1

            // Strip comments that are not inside quotes.
            var content = ""
            var inSingle = false
            var inDouble = false
            for character in raw {
                if character == "'" && !inDouble { inSingle.toggle() }
                if character == "\"" && !inSingle { inDouble.toggle() }
                if character == "#" && !inSingle && !inDouble { break }
                content.append(character)
            }

            let trimmedRight = content.replacingOccurrences(
                of: "\\s+$",
                with: "",
                options: .regularExpression
            )
            if trimmedRight.trimmingCharacters(in: .whitespaces).isEmpty { continue }

            let indent = trimmedRight.prefix { $0 == " " }.count
            let body = String(trimmedRight.dropFirst(indent))
            result.append(Line(indent: indent, content: body, number: number))
        }

        return result
    }

    private static func parseNode(_ lines: [Line], _ index: inout Int, indent: Int) throws -> JSONValue {
        guard index < lines.count else { return .null }

        let line = lines[index]
        if line.content.hasPrefix("- ") || line.content == "-" {
            return try parseSequence(lines, &index, indent: indent)
        }
        if line.content.contains(":") {
            return try parseMapping(lines, &index, indent: indent)
        }
        index += 1
        return scalar(line.content)
    }

    private static func parseSequence(_ lines: [Line], _ index: inout Int, indent: Int) throws -> JSONValue {
        var items: [JSONValue] = []

        while index < lines.count, lines[index].indent == indent,
              lines[index].content.hasPrefix("-") {
            var rest = String(lines[index].content.dropFirst())
            if rest.hasPrefix(" ") { rest.removeFirst() }

            if rest.isEmpty {
                index += 1
                if index < lines.count, lines[index].indent > indent {
                    items.append(try parseNode(lines, &index, indent: lines[index].indent))
                } else {
                    items.append(.null)
                }
                continue
            }

            // "- key: value" starts a mapping whose first line is inline.
            if rest.contains(":"), !rest.hasPrefix("'"), !rest.hasPrefix("\"") {
                var rewritten = lines
                rewritten[index] = Line(indent: indent + 2, content: rest, number: lines[index].number)
                var subIndex = index
                items.append(try parseMapping(rewritten, &subIndex, indent: indent + 2))
                index = subIndex
                continue
            }

            items.append(scalar(rest))
            index += 1
        }

        return .array(items)
    }

    private static func parseMapping(_ lines: [Line], _ index: inout Int, indent: Int) throws -> JSONValue {
        var members: [JSONValue.JSONMember] = []

        while index < lines.count, lines[index].indent == indent {
            let line = lines[index]
            guard let colon = firstUnquotedColon(line.content) else { break }

            let key = unquote(String(line.content[line.content.startIndex..<colon]))
            var rest = String(line.content[line.content.index(after: colon)...])
            if rest.hasPrefix(" ") { rest.removeFirst() }

            if rest.isEmpty {
                index += 1
                if index < lines.count, lines[index].indent > indent {
                    members.append(.init(key: key, value: try parseNode(lines, &index, indent: lines[index].indent)))
                } else {
                    members.append(.init(key: key, value: .null))
                }
                continue
            }

            if rest == "|" || rest == ">" || rest.hasPrefix("|") || rest.hasPrefix(">") {
                let folded = rest.hasPrefix(">")
                index += 1
                var block: [String] = []
                let blockIndent = index < lines.count ? lines[index].indent : indent + 2
                while index < lines.count, lines[index].indent >= blockIndent {
                    block.append(lines[index].content)
                    index += 1
                }
                let joined = folded ? block.joined(separator: " ") : block.joined(separator: "\n")
                members.append(.init(key: key, value: .string(joined)))
                continue
            }

            members.append(.init(key: key, value: scalar(rest)))
            index += 1
        }

        return .object(members)
    }

    private static func firstUnquotedColon(_ text: String) -> String.Index? {
        var inSingle = false
        var inDouble = false
        var index = text.startIndex

        while index < text.endIndex {
            let character = text[index]
            if character == "'" && !inDouble { inSingle.toggle() }
            if character == "\"" && !inSingle { inDouble.toggle() }
            if character == ":" && !inSingle && !inDouble {
                let next = text.index(after: index)
                if next == text.endIndex || text[next] == " " { return index }
            }
            index = text.index(after: index)
        }

        return nil
    }

    private static func unquote(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { return trimmed }
        if trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"") {
            return String(trimmed.dropFirst().dropLast())
        }
        if trimmed.hasPrefix("'") && trimmed.hasSuffix("'") {
            return String(trimmed.dropFirst().dropLast())
        }
        return trimmed
    }

    private static func scalar(_ raw: String) -> JSONValue {
        let text = raw.trimmingCharacters(in: .whitespaces)

        if text.hasPrefix("\"") && text.hasSuffix("\"") && text.count >= 2 {
            return .string(String(text.dropFirst().dropLast()))
        }
        if text.hasPrefix("'") && text.hasSuffix("'") && text.count >= 2 {
            return .string(String(text.dropFirst().dropLast()))
        }

        switch text.lowercased() {
        case "true", "yes", "on": return .bool(true)
        case "false", "no", "off": return .bool(false)
        case "null", "~", "": return .null
        default: break
        }

        if Double(text) != nil, text.rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789")) != nil {
            return .number(text)
        }

        return .string(text)
    }

    // MARK: Emitting

    static func emit(_ value: JSONValue, indentWidth: Int = 2) -> String {
        var output = emitNode(value, level: 0, indentWidth: indentWidth)
        if output.hasSuffix("\n") { output.removeLast() }
        return output
    }

    private static func emitNode(_ value: JSONValue, level: Int, indentWidth: Int) -> String {
        let indent = String(repeating: " ", count: level * indentWidth)

        switch value {
        case let .object(members):
            if members.isEmpty { return "{}" }
            var lines: [String] = []
            for member in members {
                let key = needsQuoting(member.key) ? "\"\(member.key)\"" : member.key
                if isNonEmptyContainer(member.value) {
                    lines.append("\(indent)\(key):")
                    lines.append(emitNode(member.value, level: level + 1, indentWidth: indentWidth))
                } else {
                    lines.append("\(indent)\(key): \(inline(member.value))")
                }
            }
            return lines.joined(separator: "\n")

        case let .array(items):
            if items.isEmpty { return "[]" }
            var lines: [String] = []
            for item in items {
                if isNonEmptyContainer(item) {
                    lines.append("\(indent)-")
                    lines.append(emitNode(item, level: level + 1, indentWidth: indentWidth))
                } else {
                    lines.append("\(indent)- \(inline(item))")
                }
            }
            return lines.joined(separator: "\n")

        default:
            return indent + inline(value)
        }
    }

    private static func isNonEmptyContainer(_ value: JSONValue) -> Bool {
        switch value {
        case let .object(members): return !members.isEmpty
        case let .array(items): return !items.isEmpty
        default: return false
        }
    }

    private static func inline(_ value: JSONValue) -> String {
        switch value {
        case let .string(text):
            return needsQuoting(text) ? "\"\(text.replacingOccurrences(of: "\"", with: "\\\""))\"" : text
        case let .number(literal): return literal
        case let .bool(flag): return flag ? "true" : "false"
        case .null: return "null"
        case .object: return "{}"
        case .array: return "[]"
        }
    }

    private static func needsQuoting(_ text: String) -> Bool {
        if text.isEmpty { return true }
        if text == "true" || text == "false" || text == "null" || text == "~" { return true }
        if Double(text) != nil { return true }
        if text.hasPrefix(" ") || text.hasSuffix(" ") { return true }

        let special = CharacterSet(charactersIn: ":#-?[]{}&*!|>'\"%@`,\n")
        return text.rangeOfCharacter(from: special) != nil
    }
}
