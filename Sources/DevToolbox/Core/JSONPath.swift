import Foundation

/// A focused JSONPath evaluator.
///
/// Supported: `$`, `.key`, `['key']`, `[0]`, `[*]`, `.*`, and recursive
/// descent `..key`. Filter expressions (`[?(@.x > 1)]`) and slices are out of
/// scope — the UI states this rather than silently returning nothing.
enum JSONPath {
    enum Segment {
        case key(String)
        case index(Int)
        case wildcard
        case recursive(String)
        case recursiveWildcard
    }

    enum Failure: LocalizedError {
        case invalid(String)

        var errorDescription: String? {
            switch self {
            case let .invalid(message): return message
            }
        }
    }

    static func parse(_ path: String) throws -> [Segment] {
        var segments: [Segment] = []
        let characters = Array(path.trimmingCharacters(in: .whitespaces))
        var index = 0

        guard !characters.isEmpty else { throw Failure.invalid("路径为空") }
        guard characters[0] == "$" else { throw Failure.invalid("路径必须以 $ 开头") }
        index = 1

        while index < characters.count {
            if characters[index] == "." {
                if index + 1 < characters.count, characters[index + 1] == "." {
                    index += 2
                    if index < characters.count, characters[index] == "*" {
                        segments.append(.recursiveWildcard)
                        index += 1
                    } else {
                        let name = readName(characters, &index)
                        guard !name.isEmpty else { throw Failure.invalid(".. 后面缺少字段名") }
                        segments.append(.recursive(name))
                    }
                    continue
                }

                index += 1
                if index < characters.count, characters[index] == "*" {
                    segments.append(.wildcard)
                    index += 1
                } else {
                    let name = readName(characters, &index)
                    guard !name.isEmpty else { throw Failure.invalid(". 后面缺少字段名") }
                    segments.append(.key(name))
                }
                continue
            }

            if characters[index] == "[" {
                index += 1
                var buffer = ""
                var quote: Character?

                while index < characters.count {
                    let character = characters[index]
                    if let active = quote {
                        if character == active { quote = nil } else { buffer.append(character) }
                        index += 1
                        continue
                    }
                    if character == "'" || character == "\"" {
                        quote = character
                        index += 1
                        continue
                    }
                    if character == "]" { break }
                    buffer.append(character)
                    index += 1
                }

                guard index < characters.count, characters[index] == "]" else {
                    throw Failure.invalid("[ 没有闭合")
                }
                index += 1

                let content = buffer.trimmingCharacters(in: .whitespaces)
                if content == "*" {
                    segments.append(.wildcard)
                } else if let value = Int(content) {
                    segments.append(.index(value))
                } else if content.hasPrefix("?") || content.contains(":") {
                    throw Failure.invalid("暂不支持过滤表达式或切片：\(content)")
                } else {
                    segments.append(.key(content))
                }
                continue
            }

            throw Failure.invalid("无法识别的字符 '\(characters[index])'")
        }

        return segments
    }

    private static func readName(_ characters: [Character], _ index: inout Int) -> String {
        var name = ""
        while index < characters.count, characters[index] != ".", characters[index] != "[" {
            name.append(characters[index])
            index += 1
        }
        return name
    }

    static func evaluate(_ root: JSONValue, path: String) throws -> [JSONValue] {
        let segments = try parse(path)
        var current: [JSONValue] = [root]

        for segment in segments {
            var next: [JSONValue] = []

            for value in current {
                switch segment {
                case let .key(name):
                    if case let .object(members) = value,
                       let member = members.first(where: { $0.key == name }) {
                        next.append(member.value)
                    }

                case let .index(position):
                    if case let .array(items) = value, items.indices.contains(position) {
                        next.append(items[position])
                    }

                case .wildcard:
                    if case let .object(members) = value {
                        next.append(contentsOf: members.map(\.value))
                    }
                    if case let .array(items) = value {
                        next.append(contentsOf: items)
                    }

                case let .recursive(name):
                    collectRecursive(value, name: name, into: &next)

                case .recursiveWildcard:
                    collectAll(value, into: &next)
                }
            }

            current = next
        }

        return current
    }

    private static func collectRecursive(_ value: JSONValue, name: String, into result: inout [JSONValue]) {
        switch value {
        case let .object(members):
            for member in members {
                if member.key == name { result.append(member.value) }
                collectRecursive(member.value, name: name, into: &result)
            }
        case let .array(items):
            for item in items {
                collectRecursive(item, name: name, into: &result)
            }
        default:
            break
        }
    }

    private static func collectAll(_ value: JSONValue, into result: inout [JSONValue]) {
        switch value {
        case let .object(members):
            for member in members {
                result.append(member.value)
                collectAll(member.value, into: &result)
            }
        case let .array(items):
            for item in items {
                result.append(item)
                collectAll(item, into: &result)
            }
        default:
            break
        }
    }
}

// MARK: - Table flattening

enum JSONTable {
    /// Flattens an object into `path → value` pairs, using dot notation.
    static func flatten(_ value: JSONValue, prefix: String = "", into row: inout [(String, String)]) {
        switch value {
        case let .object(members):
            if members.isEmpty {
                row.append((prefix.isEmpty ? "(空)" : prefix, "{}"))
                return
            }
            for member in members {
                let key = prefix.isEmpty ? member.key : "\(prefix).\(member.key)"
                flatten(member.value, prefix: key, into: &row)
            }

        case let .array(items):
            if items.isEmpty {
                row.append((prefix.isEmpty ? "(空)" : prefix, "[]"))
                return
            }
            for (index, item) in items.enumerated() {
                let key = "\(prefix)[\(index)]"
                flatten(item, prefix: key, into: &row)
            }

        case let .string(text):
            row.append((prefix, text))
        case let .number(literal):
            row.append((prefix, literal))
        case let .bool(flag):
            row.append((prefix, flag ? "true" : "false"))
        case .null:
            row.append((prefix, ""))
        }
    }

    /// Builds a table from a JSON document: arrays become rows, objects become
    /// a single row, scalars become a one-cell table.
    static func table(from root: JSONValue) -> (headers: [String], rows: [[String]]) {
        var records: [JSONValue]

        switch root {
        case let .array(items):
            records = items
        default:
            records = [root]
        }

        var flattenedRows: [[(String, String)]] = []
        var columnOrder: [String] = []
        var seen = Set<String>()

        for record in records {
            var row: [(String, String)] = []
            flatten(record, into: &row)
            flattenedRows.append(row)
            for (key, _) in row where !seen.contains(key) {
                seen.insert(key)
                columnOrder.append(key)
            }
        }

        let rows = flattenedRows.map { pairs -> [String] in
            let dictionary = Dictionary(pairs, uniquingKeysWith: { first, _ in first })
            return columnOrder.map { dictionary[$0] ?? "" }
        }

        return (columnOrder, rows)
    }

    /// Renders rows as delimited text with proper quoting.
    static func delimited(
        headers: [String],
        rows: [[String]],
        separator: Character,
        includeHeader: Bool
    ) -> String {
        var lines: [String] = []
        if includeHeader {
            lines.append(headers.map { escape($0, separator: separator) }.joined(separator: String(separator)))
        }
        for row in rows {
            lines.append(row.map { escape($0, separator: separator) }.joined(separator: String(separator)))
        }
        return lines.joined(separator: "\n")
    }

    private static func escape(_ value: String, separator: Character) -> String {
        let needsQuoting = value.contains(separator)
            || value.contains("\"")
            || value.contains("\n")
            || value.contains(",")
        guard needsQuoting else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
