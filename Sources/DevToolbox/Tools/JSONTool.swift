import SwiftUI

struct JSONToolView: View {
    private enum Mode: String, CaseIterable {
        case format = "格式化"
        case minify = "压缩"
        case sort = "排序键"
    }

    private enum Indent: String, CaseIterable {
        case two = "2 空格"
        case four = "4 空格"
        case tab = "Tab"
    }

    /// 右栏展示方式：原始文本 / 可折叠树。
    private enum ViewMode: String, CaseIterable {
        case text = "文本"
        case tree = "树"
    }

    @State private var input = ""
    @State private var indent: Indent = .two
    @State private var mode: Mode = .format
    @State private var viewMode: ViewMode = .text
    /// 树里被折叠的容器路径。空集合表示全部展开（默认与 DevToys 一致）。
    @State private var collapsed: Set<String> = []
    /// 树里当前选中的节点，用于顶部路径条展示。
    @State private var selection: JSONTreeRow?

    /// 仅用于截图验证。种子必须种在 `onAppear`：SwiftUI 会为同一页面创建
    /// 多个视图实例，放 `init` 可能作用在最终没上屏的那个上。
    nonisolated(unsafe) private static var demoSeedCount = 0

    private func seedDemoIfNeeded() {
        let env = ProcessInfo.processInfo.environment
        guard Self.demoSeedCount == 0 else { return }
        Self.demoSeedCount += 1
        guard input.isEmpty else { return }

        // 视图/模式这些跟输入内容无关，必须先解析。
        // 之前把它们写在 `guard let seed` 之后，不传输入时连 `树` 视图都切不过去。
        if let raw = env["DEVTOYS_JSON_VIEW"], let parsed = ViewMode(rawValue: raw) {
            viewMode = parsed
        }
        if let raw = env["DEVTOYS_JSON_MODE"], let parsed = Mode(rawValue: raw) {
            mode = parsed
        }
        if let raw = env["DEVTOYS_JSON_INDENT"], let parsed = Indent(rawValue: raw) {
            indent = parsed
        }

        guard let seed = env["DEVTOYS_JSON_INPUT"] else { return }
        input = seed

        // 截图专用：`all` 表示预先全部折叠，用来验证折叠行的省略号渲染。
        if env["DEVTOYS_JSON_COLLAPSE"] == "all",
           let value = try? JSONValue.parse(seed) {
            collapsed = JSONTreeBuilder.containerPaths(root: value)
        }

        // 截图专用：按路径字符串预选节点，验证路径条与选中高亮。
        if let path = env["DEVTOYS_JSON_SELECT"],
           let value = try? JSONValue.parse(seed) {
            selection = JSONTreeBuilder.rows(root: value, collapsed: collapsed)
                .first { $0.path == path }
        }
    }

    private var trimmedInput: String {
        input.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var parsed: Result<JSONValue, Error>? {
        guard !trimmedInput.isEmpty else { return nil }
        return Result { try JSONValue.parse(input) }
    }

    private var parsedValue: JSONValue? {
        guard let parsed, case let .success(value) = parsed else { return nil }
        return value
    }

    private var indentWidth: Int {
        switch indent {
        case .two: return 2
        case .four: return 4
        case .tab: return 1
        }
    }

    private var indentUnit: String { indent == .tab ? "\t" : " " }

    private var output: String {
        guard let value = parsedValue else { return "" }

        var options = JSONValue.FormatOptions()
        options.indentWidth = indentWidth
        options.indentUnit = indentUnit
        options.minify = mode == .minify
        options.sortKeys = mode == .sort
        return value.serialized(options: options)
    }

    private var errorMessage: String? {
        guard let parsed, case let .failure(error) = parsed else { return nil }
        return error.localizedDescription
    }

    private var stats: JSONValue.Stats? {
        parsedValue?.stats()
    }

    private var inputBytes: Int { input.utf8.count }

    private func humanSize(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024
        if kb < 1024 { return String(format: "%.1f KB", kb) }
        return String(format: "%.1f MB", kb / 1024)
    }

    /// 树里删除节点：重建文档并回写输入框，树随后自动重算。
    private func deleteNode(_ row: JSONTreeRow) {
        guard let root = parsedValue, let updated = root.removing(at: row.segments) else { return }

        var options = JSONValue.FormatOptions()
        options.indentWidth = indentWidth
        options.indentUnit = indentUnit
        // 当前是「压缩」模式时必须继续压缩，否则删一个节点就把
        // 用户原来一行的紧凑 JSON 展开成多行，等于擅自改了格式。
        options.minify = mode == .minify
        options.sortKeys = mode == .sort
        input = updated.serialized(options: options)

        // 删掉的正是选中节点（或它的祖先）时，选中已失效，必须清掉，
        // 否则路径条还会显示一个已经不存在的路径。
        if let current = selection,
           row.segments.count <= current.segments.count,
           current.segments.starts(with: row.segments) {
            selection = nil
        }
    }

    private var treeAccessory: AnyView {
        AnyView(
            HStack(spacing: 4) {
                ActionButton(symbol: "rectangle.compress.vertical", title: "全部折叠") {
                    if let value = parsedValue {
                        collapsed = JSONTreeBuilder.containerPaths(root: value)
                    }
                }
                ActionButton(symbol: "rectangle.expand.vertical", title: "全部展开") {
                    collapsed = []
                }
            }
        )
    }

    var body: some View {
        ToolScaffold {
            VStack(alignment: .leading, spacing: Theme.gap) {
                if let errorMessage {
                    InlineError(message: errorMessage)
                }

                SplitPanes {
                    PaneBox("输入", headerAccessory: AnyView(TextInputActions(text: $input, labeled: true))) {
                        CodeEditor(text: $input, placeholder: "粘贴 JSON…")
                    }
                } output: {
                    if viewMode == .tree {
                        PaneBox(
                            "树",
                            headerAccessory: AnyView(
                                HStack(spacing: 6) {
                                    treeAccessory
                                    CopyButton(value: output, title: "复制")
                                }
                            )
                        ) {
                            if let value = parsedValue {
                                JSONTreeView(
                                    root: value,
                                    collapsed: $collapsed,
                                    selection: $selection,
                                    onDelete: deleteNode
                                )
                            } else {
                                Text(errorMessage ?? "输入 JSON 后显示树结构")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                            }
                        }
                    } else {
                        PaneBox("输出", headerAccessory: AnyView(CopyButton(value: output, title: "复制"))) {
                            CodeEditor(text: .constant(output), isEditable: false)
                        }
                    }
                }
            }
        } controls: {
            OptionBar {
                Picker("", selection: $viewMode) {
                    ForEach(ViewMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 110)

                // 树视图不压缩也不改缩进，这些选项在树模式下无意义。
                Picker("", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
                .disabled(viewMode == .tree)

                if viewMode == .text {
                    Picker("", selection: $indent) {
                        ForEach(Indent.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 180)
                    .disabled(mode == .minify)
                }

                if let stats {
                    StatChip(label: "节点", value: "\(stats.nodes)")
                    StatChip(label: "深度", value: "\(stats.maxDepth)")
                    StatChip(label: "键", value: "\(stats.keys)")
                    // 别用 ByteCountFormatter：中文界面里它会输出 `194 bytes`，
                    // 半英半中。自己按 KB/MB 折一下，单位固定中文。
                    StatChip(label: "输入", value: humanSize(inputBytes))
                } else if errorMessage != nil {
                    StatChip(label: "状态", value: "语法错误", tint: .orange)
                }
            }
        }
        .onAppear { seedDemoIfNeeded() }
    }
}
