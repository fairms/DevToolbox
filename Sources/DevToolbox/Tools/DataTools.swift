import SwiftUI

// MARK: - JSON <-> YAML

struct YAMLToolView: View {
    private enum Direction: String, CaseIterable {
        case jsonToYAML = "JSON → YAML"
        case yamlToJSON = "YAML → JSON"
    }

    @State private var input = ""
    @State private var direction: Direction = .jsonToYAML
    @State private var indentWidth = 2

    private var trimmedInput: String {
        input.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var conversion: Result<String, Error>? {
        guard !trimmedInput.isEmpty else { return nil }
        return Result {
            switch direction {
            case .jsonToYAML:
                return YAML.emit(try JSONValue.parse(input), indentWidth: indentWidth)
            case .yamlToJSON:
                var options = JSONValue.FormatOptions()
                options.indentWidth = indentWidth
                return try YAML.parse(input).serialized(options: options)
            }
        }
    }

    private var output: String {
        guard case let .success(value)? = conversion else { return "" }
        return value
    }

    private var errorMessage: String? {
        guard case let .failure(error)? = conversion else { return nil }
        return error.localizedDescription
    }

    private var isValid: Bool {
        guard !trimmedInput.isEmpty else { return false }
        if case .success? = conversion { return true }
        return false
    }

    var body: some View {
        ToolScaffold {
            VStack(alignment: .leading, spacing: Theme.gap) {
                if let errorMessage {
                    InlineError(message: errorMessage)
                }

                SplitPanes {
                    PaneBox(direction == .jsonToYAML ? "JSON" : "YAML", headerAccessory: AnyView(TextInputActions(text: $input, labeled: true))) {
                        CodeEditor(text: $input, placeholder: direction == .jsonToYAML ? "粘贴 JSON…" : "粘贴 YAML…")
                    }
                } output: {
                    PaneBox(direction == .jsonToYAML ? "YAML" : "JSON", headerAccessory: AnyView(CopyButton(value: output, title: "复制"))) {
                        CodeEditor(text: .constant(output), isEditable: false)
                    }
                }
            }
        } controls: {
            OptionBar {
                Picker("", selection: $direction) {
                    ForEach(Direction.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 260)

                Picker("", selection: $indentWidth) {
                    Text("2 空格").tag(2)
                    Text("4 空格").tag(4)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)

                if !trimmedInput.isEmpty {
                    StatChip(
                        label: "状态",
                        value: isValid ? "语法正确" : "语法错误",
                        tint: isValid ? .green : .orange
                    )
                }

                Text("不支持锚点、别名、标签、流式集合")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

// MARK: - JSONPath

struct JSONPathToolView: View {
    @State private var input = ""
    @State private var path = "$"

    private var root: JSONValue? {
        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return try? JSONValue.parse(input)
    }

    private var matches: [JSONValue] {
        guard let root else { return [] }
        return (try? JSONPath.evaluate(root, path: path)) ?? []
    }

    private var errorMessage: String? {
        guard let root else {
            return input.isEmpty ? nil : "JSON 语法错误"
        }
        do {
            _ = try JSONPath.evaluate(root, path: path)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private var rows: [[String]] {
        matches.enumerated().map { index, value in
            var options = JSONValue.FormatOptions()
            options.minify = true
            return ["\(index + 1)", value.kind.rawValue, value.serialized(options: options)]
        }
    }

    private var matchesTSV: String {
        rows
            .map { row in
                row
                    .map { $0.replacingOccurrences(of: "\t", with: "\\t")
                        .replacingOccurrences(of: "\n", with: "\\n") }
                    .joined(separator: "\t")
            }
            .joined(separator: "\n")
    }

    private let presets = ["$", "$.*", "$[*]", "$..id", "$[0]"]

    var body: some View {
        ToolScaffold {
            VStack(alignment: .leading, spacing: Theme.gap) {
                if let errorMessage {
                    InlineError(message: errorMessage)
                }

                HStack(spacing: 8) {
                    TextField("JSONPath，例如 $.store.book[*].author", text: $path)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                }

                PaneBox("JSON", headerAccessory: AnyView(TextInputActions(text: $input, labeled: true))) {
                    CodeEditor(text: $input, placeholder: "粘贴 JSON…")
                }
                .frame(minHeight: 120)

                PaneBox("结果", headerAccessory: AnyView(CopyButton(value: matchesTSV, help: "复制结果", title: "复制"))) {
                    ResultTable(
                        headers: ["#", "类型", "值"],
                        rows: rows,
                        embedded: true,
                        emptyMessage: root == nil ? "粘贴 JSON 后查询" : "没有匹配"
                    )
                }
                .frame(minHeight: 120)
            }
        } controls: {
            OptionBar {
                ForEach(presets, id: \.self) { preset in
                    Button(preset) { path = preset }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .font(.system(size: 11, design: .monospaced))
                }

                if errorMessage == nil, root != nil {
                    StatChip(label: "命中", value: "\(matches.count)")
                }
            }
        }
    }
}

// MARK: - JSON to table

struct JSONTableToolView: View {
    private enum Delimiter: String, CaseIterable {
        case csv = "CSV"
        case tsv = "TSV"
    }

    @State private var input = ""
    @State private var delimiter: Delimiter = .csv
    @State private var includeHeader = true

    private var table: (headers: [String], rows: [[String]])? {
        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let root = try? JSONValue.parse(input) else { return nil }
        return JSONTable.table(from: root)
    }

    private var parsingError: String? {
        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        do {
            _ = try JSONValue.parse(input)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private var output: String {
        guard let table else { return "" }
        return JSONTable.delimited(
            headers: table.headers,
            rows: table.rows,
            separator: delimiter == .csv ? "," : "\t",
            includeHeader: includeHeader
        )
    }

    var body: some View {
        ToolScaffold {
            VStack(alignment: .leading, spacing: Theme.gap) {
                if let parsingError {
                    InlineError(message: parsingError)
                }

                SplitPanes {
                    PaneBox("JSON", headerAccessory: AnyView(TextInputActions(text: $input, labeled: true))) {
                        CodeEditor(text: $input, placeholder: "粘贴对象数组，例如 [{\"a\":1},{\"a\":2}]")
                    }
                } output: {
                    VStack(spacing: Theme.gap) {
                        PaneBox("预览") {
                            ResultTable(
                                headers: table?.headers ?? [],
                                rows: table?.rows ?? [],
                                embedded: true,
                                emptyMessage: "没有可展示的表格数据"
                            )
                        }
                        .frame(minHeight: 120)

                        PaneBox("分隔文本", headerAccessory: AnyView(CopyButton(value: output, title: "复制"))) {
                            CodeEditor(text: .constant(output), isEditable: false)
                        }
                        .frame(minHeight: 100)
                    }
                }
            }
        } controls: {
            OptionBar {
                Picker("", selection: $delimiter) {
                    ForEach(Delimiter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)

                Toggle("含表头", isOn: $includeHeader).toggleStyle(.checkbox)

                if let table {
                    StatChip(label: "列", value: "\(table.headers.count)")
                    StatChip(label: "行", value: "\(table.rows.count)")
                } else if !input.isEmpty {
                    StatChip(label: "状态", value: "JSON 语法错误", tint: .orange)
                }
            }
        }
    }
}

// MARK: - HTML entities

struct HTMLToolView: View {
    @State private var input = ""
    @State private var decoding = false

    private static let named: [String: String] = [
        "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"",
        "&apos;": "'", "&nbsp;": "\u{A0}", "&copy;": "©", "&reg;": "®",
        "&trade;": "™", "&hellip;": "…", "&mdash;": "—", "&ndash;": "–",
        "&times;": "×", "&divide;": "÷", "&euro;": "€", "&pound;": "£",
        "&yen;": "¥", "&cent;": "¢", "&deg;": "°", "&plusmn;": "±",
        "&frac12;": "½", "&frac14;": "¼", "&frac34;": "¾",
        "&laquo;": "«", "&raquo;": "»", "&lsquo;": "‘", "&rsquo;": "’",
        "&ldquo;": "“", "&rdquo;": "”", "&bull;": "•", "&sect;": "§",
        "&para;": "¶", "&middot;": "·"
    ]

    private static let reverse: [Character: String] = [
        "&": "&amp;", "<": "&lt;", ">": "&gt;", "\"": "&quot;", "'": "&#39;"
    ]

    private var output: String {
        decoding ? Self.decode(input) : Self.encode(input)
    }

    static func encode(_ text: String) -> String {
        var result = ""
        for character in text {
            if let entity = reverse[character] {
                result += entity
            } else {
                result.append(character)
            }
        }
        return result
    }

    static func decode(_ text: String) -> String {
        var result = ""
        var buffer = ""
        var inEntity = false

        for character in text {
            if character == "&" {
                if inEntity {
                    result += buffer
                }
                inEntity = true
                buffer = "&"
                continue
            }

            if inEntity {
                buffer.append(character)
                if character == ";" {
                    result += Self.resolve(buffer)
                    buffer = ""
                    inEntity = false
                } else if buffer.count > 12 {
                    // Not a real entity, flush as-is.
                    result += buffer
                    buffer = ""
                    inEntity = false
                }
                continue
            }

            result.append(character)
        }

        if inEntity { result += buffer }
        return result
    }

    private static func resolve(_ entity: String) -> String {
        if let named = named[entity.lowercased()] { return named }

        if entity.hasPrefix("&#x") || entity.hasPrefix("&#X") {
            let hex = entity.dropFirst(3).dropLast()
            if let code = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(code) {
                return String(Character(scalar))
            }
        }

        if entity.hasPrefix("&#") {
            let digits = entity.dropFirst(2).dropLast()
            if let code = UInt32(digits), let scalar = Unicode.Scalar(code) {
                return String(Character(scalar))
            }
        }

        return entity
    }

    var body: some View {
        ToolScaffold {
            SplitPanes {
                PaneBox("输入", headerAccessory: AnyView(TextInputActions(text: $input, labeled: true))) {
                    CodeEditor(text: $input, placeholder: "输入 HTML 片段…")
                }
            } output: {
                PaneBox("输出", headerAccessory: AnyView(CopyButton(value: output, title: "复制"))) {
                    CodeEditor(text: .constant(output), isEditable: false)
                }
            }
        } controls: {
            OptionBar {
                Picker("", selection: $decoding) {
                    Text("编码").tag(false)
                    Text("解码").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)
            }
        }
    }
}
