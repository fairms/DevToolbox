import SwiftUI

/// JSON 树视图：行号、可折叠容器、语法高亮、节点右键菜单。
///
/// 只负责渲染和交互，展开/折叠状态由外部以路径集合保存，
/// 这样删除节点重建文档后，大部分已折叠节点仍能保持折叠。
struct JSONTreeView: View {
    let root: JSONValue
    @Binding var collapsed: Set<String>
    /// 当前选中的节点路径。点击行设置，供顶部路径条展示与复制。
    @Binding var selection: JSONTreeRow?
    var onDelete: (JSONTreeRow) -> Void

    private var rows: [JSONTreeRow] {
        JSONTreeBuilder.rows(root: root, collapsed: collapsed)
    }

    /// 是否因为行数上限被截断。等于上限就认为可能还有内容没显示。
    private var isTruncated: Bool {
        rows.count >= JSONTreeBuilder.rowLimit
    }

    var body: some View {
        VStack(spacing: 0) {
            // 路径条：仅在有选中节点时出现，形态对齐 DevToys 的 `root[1].native`。
            // 放树上方而不是塞进 PaneBox 标题，是因为路径可能很长，
            // 标题栏宽度会被挤压，独立一行可截断且能单独复制。
            if let selection {
                HStack(spacing: 6) {
                    Image(systemName: "scope")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                    Text(selection.path)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer(minLength: 8)
                    PaneButton(symbol: "doc.on.doc", help: "复制节点路径") {
                        copyToPasteboard(selection.path)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Theme.subtleFill)
                Rectangle()
                    .fill(Theme.hairline)
                    .frame(height: 1)
            }

            // 行数触顶时明确告知，否则用户会以为文件只有这么多内容。
            if isTruncated {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                    Text("内容过多，仅显示前 \(JSONTreeBuilder.rowLimit) 行")
                        .font(.system(size: 10.5))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.orange)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.orange.opacity(0.1))
            }

            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        JSONTreeRowView(
                            row: row,
                            root: root,
                            isSelected: selection?.id == row.id,
                            onToggle: { toggle(row) },
                            onSelect: { selection = row },
                            onDelete: { onDelete(row) }
                        )
                    }
                }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)
        }
    }

    private func toggle(_ row: JSONTreeRow) {
        guard row.canCollapse else { return }
        if collapsed.contains(row.path) {
            collapsed.remove(row.path)
        } else {
            collapsed.insert(row.path)
        }
    }
}

struct JSONTreeRowView: View {
    let row: JSONTreeRow
    let root: JSONValue
    var isSelected: Bool = false
    let onToggle: () -> Void
    var onSelect: (() -> Void)? = nil
    let onDelete: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            Text("\(row.lineNumber)")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(width: 34, alignment: .trailing)
                .padding(.trailing, 8)

            // 缩进用透明占位，不参与命中测试，保证整行都能右键。
            Color.clear.frame(width: CGFloat(row.depth) * 14, height: 1)

            Group {
                if row.canCollapse {
                    Button(action: onToggle) {
                        Image(systemName: row.isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 12, height: 12)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Color.clear.frame(width: 12, height: 12)
                }
            }

            Text(content)
                .font(.system(size: 11.5, design: .monospaced))
                .lineLimit(1)
                .padding(.leading, 4)

            Spacer(minLength: 12)
        }
        .frame(height: 20)
        .padding(.horizontal, 8)
        .background(rowBackground)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { onSelect?() }
        .contextMenu { menu }
    }

    private var rowBackground: some View {
        Group {
            if isSelected {
                // 选中态用强调色薄底，比 hover 明显、又不抢语法高亮的色相。
                Color.accentColor.opacity(0.16)
            } else if hovering {
                Theme.hoverFill
            } else {
                Color.clear
            }
        }
    }

    /// 语法高亮：键名蓝、字符串红、数字绿、布尔紫、标点次要色。
    /// 用 `AttributedString` 拼，避免 `Text + Text` 的废弃接口。
    private var content: AttributedString {
        var result = AttributedString()

        if let key = row.key {
            append(JSONValue.quote(key), .jsonKey, to: &result)
            append(": ", .secondary, to: &result)
        }

        for segment in JSONTreeRowView.segments(for: row) {
            append(segment.text, segment.kind.tint, to: &result)
        }
        return result
    }

    private func append(_ text: String, _ color: Color, to result: inout AttributedString) {
        var piece = AttributedString(text)
        piece.foregroundColor = color
        result += piece
    }

    /// 一行里除键名外的文本片段及语义，抽成纯数据便于自测。
    /// 折叠的容器整行只产出 `{ … }` 这种形态，不会出现重复括号。
    enum SegmentKind {
        case punctuation
        case string
        case number
        case bool
        case null

        var tint: Color {
            switch self {
            case .punctuation: return .secondary
            case .string: return Color(nsColor: .systemRed)
            case .number: return Color(nsColor: .systemGreen)
            case .bool: return Color(nsColor: .systemPurple)
            case .null: return .secondary
            }
        }
    }

    struct Segment {
        let text: String
        let kind: SegmentKind
    }

    nonisolated static func segments(for row: JSONTreeRow) -> [Segment] {
        var result: [Segment] = []

        func add(_ text: String, _ kind: SegmentKind) {
            guard !text.isEmpty else { return }
            result.append(Segment(text: text, kind: kind))
        }

        switch row.role {
        case .container:
            add(row.kind == .object ? "{" : "[", .punctuation)
            if !row.isExpanded {
                add(" … ", .punctuation)
                add(row.kind == .object ? "}" : "]", .punctuation)
                if !row.isLastChild { add(",", .punctuation) }
            }
        case .closing:
            add(row.kind == .object ? "}" : "]", .punctuation)
            if !row.isLastChild { add(",", .punctuation) }
        case .value:
            if let preview = row.preview {
                let kind: SegmentKind
                switch row.kind {
                case .string: kind = .string
                case .number: kind = .number
                case .bool: kind = .bool
                default: kind = .null
                }
                add(preview, kind)
            }
            if !row.isLastChild { add(",", .punctuation) }
        }
        return result
    }

    /// 一行的纯文本内容（键名 + 片段），自测与调试用。
    nonisolated static func lineText(for row: JSONTreeRow) -> String {
        var text = ""
        if let key = row.key { text += JSONValue.quote(key) + ": " }
        text += segments(for: row).map(\.text).joined()
        return text
    }

    private var nodeValue: JSONValue? { root.value(at: row.segments) }

    private var nodeValueText: String {
        guard let nodeValue else { return "" }
        var options = JSONValue.FormatOptions()
        options.indentWidth = 2
        options.indentUnit = " "
        return nodeValue.serialized(options: options)
    }

    /// 对象成员连键一起复制；数组元素和根直接复制值。
    private var nodeText: String {
        guard let key = row.key else { return nodeValueText }
        return "\(JSONValue.quote(key)): \(nodeValueText)"
    }

    @ViewBuilder
    private var menu: some View {
        Button("复制路径") { copyToPasteboard(row.path) }
        Button("复制节点值") { copyToPasteboard(nodeValueText) }
        Button("复制节点") { copyToPasteboard(nodeText) }
        Divider()
        Button("删除节点", role: .destructive) { onDelete() }
            .disabled(!row.canDelete)
    }
}

private extension JSONValue.Kind {
    var treeTint: Color {
        switch self {
        case .object, .array: return .secondary
        case .string: return Color(nsColor: .systemRed)
        case .number: return Color(nsColor: .systemGreen)
        case .bool: return Color(nsColor: .systemPurple)
        case .null: return .secondary
        }
    }
}

private extension Color {
    static var jsonKey: Color { Color(nsColor: .systemBlue) }
}
