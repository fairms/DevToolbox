import SwiftUI

// MARK: - Regex

struct RegexToolView: View {
    @State private var pattern = ""
    @State private var input = ""
    @State private var replacement = ""
    @State private var caseInsensitive = false
    @State private var anchorsMatchLines = true
    @State private var dotMatchesNewlines = false

    private var options: NSRegularExpression.Options {
        var result: NSRegularExpression.Options = []
        if caseInsensitive { result.insert(.caseInsensitive) }
        if anchorsMatchLines { result.insert(.anchorsMatchLines) }
        if dotMatchesNewlines { result.insert(.dotMatchesLineSeparators) }
        return result
    }

    private var regex: NSRegularExpression? {
        guard !pattern.isEmpty else { return nil }
        return try? NSRegularExpression(pattern: pattern, options: options)
    }

    private var patternError: String? {
        guard !pattern.isEmpty, regex == nil else { return nil }
        do {
            _ = try NSRegularExpression(pattern: pattern, options: options)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private var nsInput: NSString { input as NSString }

    private var matchRows: [[String]] {
        guard let regex else { return [] }
        let matches = regex.matches(
            in: input,
            options: [],
            range: NSRange(location: 0, length: nsInput.length)
        )

        return matches.enumerated().map { index, match in
            let matched = match.range.location == NSNotFound
                ? ""
                : nsInput.substring(with: match.range)

            var groups: [String] = []
            if match.numberOfRanges > 1 {
                for groupIndex in 1..<match.numberOfRanges {
                    let range = match.range(at: groupIndex)
                    groups.append(range.location == NSNotFound ? "∅" : nsInput.substring(with: range))
                }
            }

            return [
                "\(index + 1)",
                "\(match.range.location)",
                matched,
                groups.isEmpty ? "—" : groups.joined(separator: " │ ")
            ]
        }
    }

    private var replaced: String {
        guard let regex else { return "" }
        return regex.stringByReplacingMatches(
            in: input,
            options: [],
            range: NSRange(location: 0, length: nsInput.length),
            withTemplate: replacement
        )
    }

    var body: some View {
        ToolScaffold {
            VStack(alignment: .leading, spacing: Theme.gap) {
                if let patternError {
                    InlineError(message: patternError)
                }

                HStack(spacing: 6) {
                    TextField("正则表达式", text: $pattern)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                    ActionButton(symbol: "doc.on.clipboard", title: "粘贴", help: "从剪贴板粘贴") {
                        if let text = NSPasteboard.general.string(forType: .string) { pattern = text }
                    }
                    ActionButton(symbol: "xmark", title: "清空") { pattern = "" }
                }

                PaneBox("测试文本", headerAccessory: AnyView(TextInputActions(text: $input, labeled: true))) {
                    CodeEditor(text: $input, placeholder: "输入要匹配的文本…")
                }
                .frame(minHeight: 110)

                PaneBox("匹配结果") {
                    ResultTable(
                        headers: ["#", "位置", "匹配", "分组"],
                        rows: matchRows,
                        embedded: true,
                        emptyMessage: pattern.isEmpty ? "输入正则表达式" : "没有匹配"
                    )
                }
                .frame(minHeight: 110)

                PaneBox("替换", headerAccessory: AnyView(CopyButton(value: replaced, help: "复制替换结果", title: "复制"))) {
                    VStack(spacing: 8) {
                        TextField("替换模板，可用 $1 $2 引用分组", text: $replacement)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))

                        CodeEditor(text: .constant(replaced), isEditable: false)
                    }
                    .padding(8)
                }
                .frame(minHeight: 100)
            }
        } controls: {
            OptionBar {
                Toggle("忽略大小写", isOn: $caseInsensitive).toggleStyle(.checkbox)
                Toggle("^$ 按行", isOn: $anchorsMatchLines).toggleStyle(.checkbox)
                Toggle(". 匹配换行", isOn: $dotMatchesNewlines).toggleStyle(.checkbox)

                if !pattern.isEmpty, patternError == nil {
                    StatChip(label: "匹配", value: "\(matchRows.count) 处")
                }
            }
        }
    }
}

// MARK: - Text analyzer

struct TextAnalyzerView: View {
    @State private var input = ""
    @State private var topN = 20

    private var characters: Int { input.count }
    private var charactersNoSpace: Int {
        input.filter { !$0.isWhitespace && !$0.isNewline }.count
    }
    private var words: Int {
        input.split { $0.isWhitespace || $0.isNewline }.count
    }
    private var lines: Int {
        input.isEmpty ? 0 : input.components(separatedBy: "\n").count
    }
    private var bytes: Int { input.utf8.count }
    private var paragraphs: Int {
        input.components(separatedBy: "\n\n").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
    }
    private var longestLine: String {
        input.components(separatedBy: "\n").max { $0.count < $1.count } ?? ""
    }

    private var charFrequency: [[String]] {
        var counts: [Character: Int] = [:]
        for character in input where !character.isWhitespace && !character.isNewline {
            counts[character, default: 0] += 1
        }
        return counts
            .sorted { $0.value > $1.value }
            .prefix(max(1, topN))
            .map { ["\($0.key)", "\($0.value)"] }
    }

    private var wordFrequency: [[String]] {
        var counts: [String: Int] = [:]
        for word in input.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
            counts[String(word), default: 0] += 1
        }
        return counts
            .sorted { $0.value > $1.value }
            .prefix(max(1, topN))
            .map { [$0.key, "\($0.value)"] }
    }

    private var statsTSV: String {
        [
            ("字符", "\(characters)"),
            ("不含空白", "\(charactersNoSpace)"),
            ("词", "\(words)"),
            ("行", "\(lines)"),
            ("段落", "\(paragraphs)"),
            ("字节", "\(bytes)"),
            ("最长行", "\(longestLine.count)")
        ]
        .map { "\($0.0)\t\($0.1)" }
        .joined(separator: "\n")
    }

    var body: some View {
        ToolScaffold {
            VStack(spacing: Theme.gap) {
                PaneBox("文本", headerAccessory: AnyView(TextInputActions(text: $input, labeled: true))) {
                    CodeEditor(text: $input, placeholder: "粘贴要分析的文本…")
                }
                .frame(minHeight: 120)

                HStack(spacing: Theme.gap) {
                    PaneBox("字符频率") {
                        ResultTable(
                            headers: ["字符", "次数"],
                            rows: charFrequency,
                            embedded: true,
                            emptyMessage: "没有数据"
                        )
                    }
                    .frame(minWidth: 220)

                    PaneBox("词频") {
                        ResultTable(
                            headers: ["词", "次数"],
                            rows: wordFrequency,
                            embedded: true,
                            emptyMessage: "没有数据"
                        )
                    }
                    .frame(minWidth: 220)
                }
                .frame(minHeight: 130)
            }
        } controls: {
            OptionBar {
                StatChip(label: "字符", value: "\(characters)")
                StatChip(label: "不含空白", value: "\(charactersNoSpace)")
                StatChip(label: "词", value: "\(words)")
                StatChip(label: "行", value: "\(lines)")
                StatChip(label: "段落", value: "\(paragraphs)")
                StatChip(label: "字节", value: "\(bytes)")
                StatChip(label: "最长行", value: "\(longestLine.count) 字符")
                Stepper("Top \(topN)", value: $topN, in: 5...100)
                    .frame(width: 100)
                ActionButton(symbol: "doc.on.doc", title: "复制统计") {
                    copyToPasteboard(statsTSV)
                }
            }
        }
    }
}

// MARK: - List compare

struct ListCompareToolView: View {
    private enum Operation: String, CaseIterable {
        case intersection = "交集"
        case onlyLeft = "仅左"
        case onlyRight = "仅右"
        case union = "并集"
        case dedupe = "去重"
    }

    @State private var left = ""
    @State private var right = ""
    private enum Separator: String, CaseIterable {
        case lines = "每行"
        case comma = "逗号"
        case space = "空格"
    }

    @State private var operation: Operation = .intersection
    @State private var separator: Separator = .lines
    @State private var ignoreCase = true
    @State private var trim = true
    @State private var ignoreEmpty = true

    private var separatorValue: String {
        switch separator {
        case .lines: return "\n"
        case .comma: return ","
        case .space: return " "
        }
    }

    private func parse(_ text: String) -> [String] {
        text.components(separatedBy: separator == .lines ? .newlines : CharacterSet(charactersIn: separatorValue))
            .map { trim ? $0.trimmingCharacters(in: .whitespaces) : $0 }
            .filter { !ignoreEmpty || !$0.isEmpty }
    }

    private func key(_ value: String) -> String {
        ignoreCase ? value.lowercased() : value
    }

    private var result: [String] {
        let a = parse(left)
        let b = parse(right)

        switch operation {
        case .intersection:
            let setB = Set(b.map(key))
            return a.filter { setB.contains(key($0)) }.uniqued(by: key)

        case .onlyLeft:
            let setB = Set(b.map(key))
            return a.filter { !setB.contains(key($0)) }.uniqued(by: key)

        case .onlyRight:
            let setA = Set(a.map(key))
            return b.filter { !setA.contains(key($0)) }.uniqued(by: key)

        case .union:
            return (a + b).uniqued(by: key)

        case .dedupe:
            return a.uniqued(by: key)
        }
    }

    private var rows: [[String]] {
        result.enumerated().map { ["\($0.offset + 1)", $0.element] }
    }

    private var summary: String {
        "\(result.count) 项"
    }

    var body: some View {
        ToolScaffold {
            VStack(spacing: Theme.gap) {
                HStack(spacing: 10) {
                    PaneBox("列表 A", headerAccessory: AnyView(TextInputActions(text: $left, labeled: true))) {
                        CodeEditor(text: $left, placeholder: "每行一项…")
                    }
                    PaneBox("列表 B", headerAccessory: AnyView(TextInputActions(text: $right, labeled: true))) {
                        CodeEditor(text: $right, placeholder: "每行一项…")
                    }
                }
                .frame(minHeight: 120)

                PaneBox("结果", headerAccessory: AnyView(
                    CopyButton(value: result.joined(separator: separatorValue), title: "复制")
                )) {
                    ResultTable(
                        headers: ["#", "值"],
                        rows: rows,
                        embedded: true,
                        emptyMessage: "没有结果"
                    )
                }
                .frame(minHeight: 120)
            }
        } controls: {
            OptionBar {
                Picker("", selection: $operation) {
                    ForEach(Operation.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 320)

                Picker("", selection: $separator) {
                    ForEach(Separator.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 170)

                Toggle("忽略大小写", isOn: $ignoreCase).toggleStyle(.checkbox)
                Toggle("去空白", isOn: $trim).toggleStyle(.checkbox)
                Toggle("忽略空行", isOn: $ignoreEmpty).toggleStyle(.checkbox)

                StatChip(label: "结果", value: summary)
            }
        }
    }
}

// MARK: - SQL formatter

enum SQLFormatter {
    private static let majorKeywords: Set<String> = [
        "SELECT", "FROM", "WHERE", "GROUP BY", "ORDER BY", "HAVING", "LIMIT",
        "OFFSET", "UNION", "UNION ALL", "INSERT INTO", "VALUES", "UPDATE", "SET",
        "DELETE FROM", "LEFT JOIN", "RIGHT JOIN", "INNER JOIN", "OUTER JOIN",
        "FULL JOIN", "CROSS JOIN", "JOIN", "ON", "RETURNING", "WITH"
    ]

    private static let allKeywords: Set<String> = [
        "SELECT", "FROM", "WHERE", "GROUP", "BY", "ORDER", "HAVING", "LIMIT", "OFFSET",
        "UNION", "ALL", "INSERT", "INTO", "VALUES", "UPDATE", "SET", "DELETE", "LEFT",
        "RIGHT", "INNER", "OUTER", "FULL", "CROSS", "JOIN", "ON", "AS", "AND", "OR",
        "NOT", "NULL", "IS", "IN", "EXISTS", "BETWEEN", "LIKE", "DISTINCT", "COUNT",
        "SUM", "AVG", "MIN", "MAX", "CASE", "WHEN", "THEN", "ELSE", "END", "WITH",
        "RETURNING", "ASC", "DESC", "CREATE", "TABLE", "INDEX", "PRIMARY", "KEY"
    ]

    static func format(_ sql: String, uppercase: Bool, indentWidth: Int) -> String {
        let tokens = tokenize(sql)
        var output = ""
        let indent = String(repeating: " ", count: indentWidth)

        for (index, token) in tokens.enumerated() {
            let upper = token.uppercased()
            let isComment = token.hasPrefix("--") || token.hasPrefix("/*")

            // Merge two-word clause keywords so "GROUP BY" stays on one line.
            var isMajor = majorKeywords.contains(upper)
            if index + 1 < tokens.count {
                let combined = upper + " " + tokens[index + 1].uppercased()
                if majorKeywords.contains(combined) { isMajor = true }
            }

            let rendered = uppercase && allKeywords.contains(upper) ? upper : token

            if isComment {
                if !output.isEmpty { output += "\n" }
                output += rendered
                continue
            }

            if isMajor {
                if !output.isEmpty { output += "\n" }
                output += rendered
                continue
            }

            if upper == "AND" || upper == "OR" {
                if !output.isEmpty { output += "\n" + indent }
                output += rendered
                continue
            }

            if output.hasSuffix("\n") || output.isEmpty {
                output += rendered
            } else {
                output += " " + rendered
            }
        }

        return output
    }

    /// Splits into words, comments, quoted values/identifiers and punctuation.
    private static func tokenize(_ sql: String) -> [String] {
        let characters = Array(sql)
        var tokens: [String] = []
        var index = 0

        let punctuation: Set<Character> = [",", "(", ")", ";", "[", "]"]

        func isBoundary(_ character: Character) -> Bool {
            character.isWhitespace || punctuation.contains(character)
        }

        while index < characters.count {
            let character = characters[index]

            if character.isWhitespace {
                index += 1
                continue
            }

            // Line comment: keep it verbatim and never uppercase it.
            if character == "-", index + 1 < characters.count, characters[index + 1] == "-" {
                var text = ""
                while index < characters.count, characters[index] != "\n" {
                    text.append(characters[index])
                    index += 1
                }
                tokens.append(text)
                continue
            }

            // Block comment.
            if character == "/", index + 1 < characters.count, characters[index + 1] == "*" {
                var text = ""
                while index < characters.count {
                    text.append(characters[index])
                    if characters[index] == "*", index + 1 < characters.count, characters[index + 1] == "/" {
                        text.append("/")
                        index += 2
                        break
                    }
                    index += 1
                }
                tokens.append(text)
                continue
            }

            // Strings, double-quoted identifiers, backtick identifiers, [brackets].
            if character == "'" || character == "\"" || character == "`" || character == "[" {
                let closing: Character = character == "[" ? "]" : character
                var text = ""
                text.append(character)
                index += 1
                while index < characters.count {
                    let current = characters[index]
                    text.append(current)
                    index += 1
                    if current == closing {
                        // SQL escapes a quote by doubling it.
                        if index < characters.count, characters[index] == closing {
                            text.append(characters[index])
                            index += 1
                            continue
                        }
                        break
                    }
                }
                tokens.append(text)
                continue
            }

            if punctuation.contains(character) {
                tokens.append(String(character))
                index += 1
                continue
            }

            var word = ""
            while index < characters.count, !isBoundary(characters[index]) {
                word.append(characters[index])
                index += 1
            }
            if !word.isEmpty { tokens.append(word) }
        }

        return tokens
    }
}

struct SQLToolView: View {
    @State private var input = ""
    @State private var uppercase = true
    @State private var indentWidth = 2

    private var output: String {
        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        return SQLFormatter.format(input, uppercase: uppercase, indentWidth: indentWidth)
    }

    var body: some View {
        ToolScaffold {
            SplitPanes {
                PaneBox("SQL", headerAccessory: AnyView(TextInputActions(text: $input, labeled: true))) {
                    CodeEditor(text: $input, placeholder: "粘贴 SQL…")
                }
            } output: {
                PaneBox("格式化结果", headerAccessory: AnyView(CopyButton(value: output, title: "复制"))) {
                    CodeEditor(text: .constant(output), isEditable: false)
                }
            }
        } controls: {
            OptionBar {
                Toggle("关键字大写", isOn: $uppercase).toggleStyle(.checkbox)

                Picker("", selection: $indentWidth) {
                    Text("2 空格").tag(2)
                    Text("4 空格").tag(4)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)

                StatChip(label: "行", value: "\(output.components(separatedBy: "\n").count)")
            }
        }
    }
}

// MARK: - Helpers

extension Array where Element == String {
    func uniqued(by key: (String) -> String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for value in self {
            let k = key(value)
            if seen.insert(k).inserted {
                result.append(value)
            }
        }
        return result
    }
}
