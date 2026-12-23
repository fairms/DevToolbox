import Foundation

/// A parsed JSON document that preserves member order and raw number literals.
///
/// This exists instead of `JSONSerialization` for two reasons: that API reorders
/// object keys and silently truncates integers beyond 2^53. Both are unacceptable
/// in a developer tool.
indirect enum JSONValue {
    case object([JSONMember])
    case array([JSONValue])
    case string(String)
    case number(String)
    case bool(Bool)
    case null

    struct JSONMember {
        let key: String
        let value: JSONValue
    }

    enum Kind: String {
        case object = "对象"
        case array = "数组"
        case string = "字符串"
        case number = "数字"
        case bool = "布尔"
        case null = "null"
    }

    var kind: Kind {
        switch self {
        case .object: return .object
        case .array: return .array
        case .string: return .string
        case .number: return .number
        case .bool: return .bool
        case .null: return .null
        }
    }

    /// Rough size metrics used by the statistics panel.
    struct Stats {
        var nodes = 0
        var maxDepth = 0
        var keys = 0
        var arrays = 0
    }

    func stats(depth: Int = 1) -> Stats {
        var result = Stats()
        result.nodes = 1
        result.maxDepth = depth

        switch self {
        case let .object(members):
            result.keys = members.count
            for member in members {
                let child = member.value.stats(depth: depth + 1)
                result.nodes += child.nodes
                result.keys += child.keys
                result.arrays += child.arrays
                result.maxDepth = max(result.maxDepth, child.maxDepth)
            }
        case let .array(items):
            result.arrays = 1
            for item in items {
                let child = item.stats(depth: depth + 1)
                result.nodes += child.nodes
                result.keys += child.keys
                result.arrays += child.arrays
                result.maxDepth = max(result.maxDepth, child.maxDepth)
            }
        default:
            break
        }

        return result
    }
}

// MARK: - Parsing

extension JSONValue {
    enum ParseError: LocalizedError {
        case invalid(String, Int)

        var errorDescription: String? {
            switch self {
            case let .invalid(message, offset):
                return "第 \(offset) 个字符附近：\(message)"
            }
        }
    }

    static func parse(_ text: String) throws -> JSONValue {
        var parser = Parser(characters: Array(text))
        return try parser.parseDocument()
    }

    private struct Parser {
        let characters: [Character]
        var index = 0

        init(characters: [Character]) {
            self.characters = characters
        }

        mutating func parseDocument() throws -> JSONValue {
            skipWhitespace()
            let value = try parseValue()
            skipWhitespace()
            if index < characters.count {
                throw ParseError.invalid("JSON 结束后还有多余内容", index)
            }
            return value
        }

        mutating func parseValue() throws -> JSONValue {
            skipWhitespace()
            guard index < characters.count else {
                throw ParseError.invalid("内容意外结束", index)
            }

            switch characters[index] {
            case "{": return try parseObject()
            case "[": return try parseArray()
            case "\"": return .string(try parseString())
            case "t", "f": return .bool(try parseBool())
            case "n": try parseNull(); return .null
            case "-", "0"..."9": return .number(try parseNumber())
            default:
                throw ParseError.invalid("无法识别的值", index)
            }
        }

        mutating func parseObject() throws -> JSONValue {
            index += 1 // {
            skipWhitespace()

            var members: [JSONMember] = []

            if index < characters.count, characters[index] == "}" {
                index += 1
                return .object(members)
            }

            while true {
                skipWhitespace()
                guard index < characters.count, characters[index] == "\"" else {
                    throw ParseError.invalid("对象的键必须是字符串", index)
                }
                let key = try parseString()

                skipWhitespace()
                guard index < characters.count, characters[index] == ":" else {
                    throw ParseError.invalid("键后面缺少冒号", index)
                }
                index += 1

                let value = try parseValue()
                members.append(JSONMember(key: key, value: value))

                skipWhitespace()
                guard index < characters.count else {
                    throw ParseError.invalid("对象没有闭合", index)
                }

                if characters[index] == "," {
                    index += 1
                    continue
                }
                if characters[index] == "}" {
                    index += 1
                    return .object(members)
                }
                throw ParseError.invalid("对象里出现了意外字符", index)
            }
        }

        mutating func parseArray() throws -> JSONValue {
            index += 1 // [
            skipWhitespace()

            var items: [JSONValue] = []

            if index < characters.count, characters[index] == "]" {
                index += 1
                return .array(items)
            }

            while true {
                items.append(try parseValue())

                skipWhitespace()
                guard index < characters.count else {
                    throw ParseError.invalid("数组没有闭合", index)
                }

                if characters[index] == "," {
                    index += 1
                    continue
                }
                if characters[index] == "]" {
                    index += 1
                    return .array(items)
                }
                throw ParseError.invalid("数组里出现了意外字符", index)
            }
        }

        mutating func parseString() throws -> String {
            let start = index
            index += 1 // opening quote

            while index < characters.count {
                let character = characters[index]
                if character == "\\" {
                    index += 2
                    continue
                }
                if character == "\"" {
                    index += 1
                    let raw = String(characters[start..<index])
                    return try decodeString(raw)
                }
                index += 1
            }

            throw ParseError.invalid("字符串没有闭合", start)
        }

        /// Turns the raw quoted literal into its actual text value.
        func decodeString(_ raw: String) throws -> String {
            var result = ""
            result.reserveCapacity(raw.count)
            var iterator = raw.dropFirst().dropLast().makeIterator()

            while let character = iterator.next() {
                guard character == "\\" else {
                    result.append(character)
                    continue
                }

                guard let escaped = iterator.next() else {
                    throw ParseError.invalid("转义符后面没有内容", index)
                }

                switch escaped {
                case "\"": result.append("\"")
                case "\\": result.append("\\")
                case "/": result.append("/")
                case "b": result.append("\u{8}")
                case "f": result.append("\u{C}")
                case "n": result.append("\n")
                case "r": result.append("\r")
                case "t": result.append("\t")
                case "u":
                    var hex = ""
                    for _ in 0..<4 {
                        guard let digit = iterator.next() else {
                            throw ParseError.invalid("\\u 后面不足 4 位", index)
                        }
                        hex.append(digit)
                    }
                    guard let code = UInt32(hex, radix: 16),
                          let scalar = Unicode.Scalar(code) else {
                        throw ParseError.invalid("\\u\(hex) 不是合法码位", index)
                    }
                    result.append(Character(scalar))
                default:
                    throw ParseError.invalid("未知转义 \\\(escaped)", index)
                }
            }

            return result
        }

        mutating func parseNumber() throws -> String {
            let start = index
            let allowed = Set("-+.eE0123456789")

            while index < characters.count, allowed.contains(characters[index]) {
                index += 1
            }

            let literal = String(characters[start..<index])
            guard !literal.isEmpty else {
                throw ParseError.invalid("空数字", start)
            }
            return literal
        }

        mutating func parseBool() throws -> Bool {
            let start = index
            while index < characters.count, characters[index].isLetter {
                index += 1
            }
            let literal = String(characters[start..<index])
            switch literal {
            case "true": return true
            case "false": return false
            default: throw ParseError.invalid("未知的字面量 '\(literal)'", start)
            }
        }

        mutating func parseNull() throws {
            let start = index
            while index < characters.count, characters[index].isLetter {
                index += 1
            }
            guard String(characters[start..<index]) == "null" else {
                throw ParseError.invalid("未知的字面量", start)
            }
        }

        mutating func skipWhitespace() {
            while index < characters.count, characters[index].isWhitespace {
                index += 1
            }
        }
    }
}

// MARK: - Serializing

extension JSONValue {
    struct FormatOptions {
        var indentWidth = 2
        var indentUnit = " "
        var minify = false
        var sortKeys = false
    }

    func serialized(options: FormatOptions) -> String {
        var output = ""
        write(into: &output, options: options, depth: 0)
        return output
    }

    private func write(into output: inout String, options: FormatOptions, depth: Int) {
        let indent = String(repeating: options.indentUnit, count: depth * options.indentWidth)
        let childIndent = String(repeating: options.indentUnit, count: (depth + 1) * options.indentWidth)
        let newline = options.minify ? "" : "\n"
        let space = options.minify ? "" : " "

        switch self {
        case let .object(members):
            if members.isEmpty {
                output += "{}"
                return
            }

            let ordered = options.sortKeys
                ? members.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
                : members

            output += "{"
            for (offset, member) in ordered.enumerated() {
                output += newline
                output += options.minify ? "" : childIndent
                output += Self.quote(member.key)
                output += ":"
                output += space
                member.value.write(into: &output, options: options, depth: depth + 1)
                if offset < ordered.count - 1 {
                    output += ","
                }
            }
            output += newline
            output += options.minify ? "" : indent
            output += "}"

        case let .array(items):
            if items.isEmpty {
                output += "[]"
                return
            }

            output += "["
            for (offset, item) in items.enumerated() {
                output += newline
                output += options.minify ? "" : childIndent
                item.write(into: &output, options: options, depth: depth + 1)
                if offset < items.count - 1 {
                    output += ","
                }
            }
            output += newline
            output += options.minify ? "" : indent
            output += "]"

        case let .string(value):
            output += Self.quote(value)

        case let .number(literal):
            output += literal

        case let .bool(value):
            output += value ? "true" : "false"

        case .null:
            output += "null"
        }
    }

    static func quote(_ value: String) -> String {
        var result = "\""
        for character in value.unicodeScalars {
            switch character {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            case "\u{8}": result += "\\b"
            case "\u{C}": result += "\\f"
            default:
                if character.value < 0x20 {
                    result += String(format: "\\u%04x", character.value)
                } else {
                    result.unicodeScalars.append(character)
                }
            }
        }
        result += "\""
        return result
    }
}

/// Backwards-compatible facade used by the JWT tool and the self-test.
enum JSONFormatter {
    typealias Failure = JSONValue.ParseError

    static func format(
        _ text: String,
        indentWidth: Int,
        minify: Bool,
        sortKeys: Bool = false
    ) throws -> String {
        let value = try JSONValue.parse(text)
        var options = JSONValue.FormatOptions()
        options.indentWidth = indentWidth
        options.minify = minify
        options.sortKeys = sortKeys
        return value.serialized(options: options)
    }
}
