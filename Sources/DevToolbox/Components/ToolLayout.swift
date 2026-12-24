import SwiftUI

/// A solid editor pane laid out like a modern split editor: a small title tag
/// at the top, content filling the middle, and a quiet action strip at the
/// bottom. Controls stay out of the top-right corner and the content layer
/// remains free of Liquid Glass so code stays readable.
struct PaneBox<Content: View>: View {
    let title: String
    /// 标题栏右侧的主操作。放这里而不是底栏：卡片顶部有充足横向空间，
    /// 带文字的按钮一眼可见；30pt 高的底栏放小图标等于把重要操作藏起来。
    var headerAccessory: AnyView?
    var leadingAccessory: AnyView?
    var accessory: AnyView?
    @ViewBuilder var content: () -> Content

    @Environment(\.paneSurface) private var surface
    @Environment(\.colorScheme) private var colorScheme

    /// When true the card hugs its content instead of claiming every pixel
    /// the parent offers. Needed for short, fixed-height bodies such as the
    /// number-base bit grid — the default `maxHeight: .infinity` made a
    /// single row of `00000000` swallow half the window.
    var fitsContent: Bool = false

    init(
        _ title: String,
        headerAccessory: AnyView? = nil,
        leadingAccessory: AnyView? = nil,
        accessory: AnyView? = nil,
        fitsContent: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.headerAccessory = headerAccessory
        self.leadingAccessory = leadingAccessory
        self.accessory = accessory
        self.fitsContent = fitsContent
        self.content = content
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                Spacer(minLength: 0)
                if let headerAccessory {
                    headerAccessory
                }
            }
            .padding(EdgeInsets(top: 8, leading: 10, bottom: 6, trailing: 10))
            .background(surface.background(isDark: colorScheme == .dark, extra: Theme.paneHeaderFill))

            content()
                .frame(maxWidth: .infinity, maxHeight: fitsContent ? nil : .infinity, alignment: .topLeading)
                .padding(.horizontal, 10)
                .background(surface.background(isDark: colorScheme == .dark))

            if accessory != nil || leadingAccessory != nil {
                Rectangle()
                    .fill(Theme.hairline)
                    .frame(height: 1)

                HStack(spacing: 6) {
                    if let leadingAccessory {
                        leadingAccessory
                    }
                    Spacer(minLength: 0)
                    if let accessory {
                        accessory
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .frame(height: 30)
                .background(surface.background(isDark: colorScheme == .dark, extra: Theme.paneFooterFill))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: fitsContent ? nil : .infinity, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous)
                .strokeBorder(Theme.hairlineStrong, lineWidth: 1)
        )
    }
}

/// 当前工具页是否处于激活状态。
///
/// 页面用 `opacity(0)` 隐藏来保留 `@State`，但 SwiftUI 的 opacity **不会**
/// 改底层 NSView 的 `alphaValue`（实测祖先最小 alpha 仍是 1.0）。于是隐藏页
/// 里的 `NSTextView` 照样向窗口注册 I-beam 光标区，鼠标在黑话界面上任何
/// 位置都会变成文本光标。这个环境值让 AppKit 层能真正把自己藏起来。
private struct PageActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var pageActive: Bool {
        get { self[PageActiveKey.self] }
        set { self[PageActiveKey.self] = newValue }
    }
}

/// 带文字的显眼操作按钮，用于卡片标题栏里的主操作。
///
/// 底栏只有 30pt 高，20×20 的纯图标按钮等于把「复制」「生成」这类最重要的
/// 动作藏起来——用户要先把鼠标移上去读 tooltip 才知道是什么。这个按钮改成
/// 「图标 + 文字」，高度和 `ChipToggle` 一致（约 20pt），放在标题栏右侧空间
/// 充裕的位置，一眼就能看到。
struct ActionButton: View {
    enum Style {
        /// 次要操作：淡填充 + 次文字色。
        case standard
        /// 主操作：强调色填充 + 白字。
        case prominent
        /// 指定色调的主操作（例如加密绿色、解密橙色）。
        case tinted(Color)
    }

    let symbol: String
    let title: String
    var style: Style = .standard
    var help: String?
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: titleWeight))
                    .lineLimit(1)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(background)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help ?? title)
    }

    private var titleWeight: Font.Weight {
        switch style {
        case .prominent, .tinted: return .semibold
        case .standard: return .regular
        }
    }

    private var foreground: Color {
        switch style {
        case .prominent, .tinted:
            return .white
        case .standard:
            return hovering ? .primary : .secondary
        }
    }

    private var background: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(fillColor)
    }

    private var fillColor: Color {
        switch style {
        case .prominent:
            return hovering ? Color.accentColor.opacity(0.85) : Color.accentColor
        case let .tinted(color):
            return hovering ? color.opacity(0.85) : color
        case .standard:
            return hovering ? Color.primary.opacity(0.10) : Theme.hoverFill
        }
    }
}

/// Compact icon button that lives in a pane's bottom action strip.
struct PaneButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(hovering ? Color.primary : Color.secondary)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// Shared chrome for a tool page. The title stays in the navigation bar, while
/// all controls live in the content area directly above the panes — never in
/// the toolbar's top-right corner.
struct ToolScaffold<Content: View, Controls: View>: View {
    @ViewBuilder var content: () -> Content
    @ViewBuilder var controls: () -> Controls

    init(
        @ViewBuilder content: @escaping () -> Content,
        @ViewBuilder controls: @escaping () -> Controls
    ) {
        self.content = content
        self.controls = controls
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            controls()
            content()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(Theme.pagePadding)
        .background(Theme.workspace)
    }
}

extension ToolScaffold where Controls == EmptyView {
    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
        self.controls = { EmptyView() }
    }
}

/// Standard paste + clear actions for every editable input pane.
///
/// `labeled` 为 true 时放进卡片标题栏，用带文字的 `ActionButton`；
/// 留在底栏的调用点保持原来的小图标，避免把 30pt 高的条撑破。
struct TextInputActions: View {
    @Binding var text: String
    var labeled: Bool = false

    var body: some View {
        HStack(spacing: labeled ? 6 : 2) {
            if labeled {
                ActionButton(symbol: "doc.on.clipboard", title: "粘贴", help: "从剪贴板粘贴") {
                    paste()
                }
                ActionButton(symbol: "xmark", title: "清空", help: "清空") {
                    text = ""
                }
            } else {
                PaneButton(symbol: "doc.on.clipboard", help: "从剪贴板粘贴") {
                    paste()
                }
                PaneButton(symbol: "xmark", help: "清空") {
                    text = ""
                }
            }
        }
    }

    private func paste() {
        if let value = NSPasteboard.general.string(forType: .string) {
            text = value
        }
    }
}

/// Copy button that confirms the action instead of silently writing to the
/// pasteboard. Used by every output pane.
struct CopyButton: View {
    let value: String
    var help: String = "复制结果"
    /// 非空时渲染成带文字的 `ActionButton`，用于卡片标题栏等空间充裕的位置；
    /// 表格行内、详情行这类密集场景保持 nil（纯图标 20×20）。
    var title: String? = nil
    var style: ActionButton.Style = .standard

    @State private var copied = false

    var body: some View {
        if let title {
            ActionButton(
                symbol: copied ? "checkmark" : "doc.on.doc",
                title: copied ? "已复制" : title,
                style: style,
                help: copied ? "已复制" : help
            ) {
                performCopy()
            }
        } else {
            PaneButton(
                symbol: copied ? "checkmark" : "doc.on.doc",
                help: copied ? "已复制" : help
            ) {
                performCopy()
            }
        }
    }

    private func performCopy() {
        copyToPasteboard(value)
        copied = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            copied = false
        }
    }
}

/// Two independent panes with a gap between them, so each block reads as its
/// own card instead of two halves of a single surface.
struct SplitPanes<Input: View, Output: View>: View {
    @ViewBuilder var input: () -> Input
    @ViewBuilder var output: () -> Output

    var body: some View {
        HStack(spacing: Theme.gap) {
            input()
                .environment(\.paneSurface, PaneSurface.input)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            output()
                .environment(\.paneSurface, PaneSurface.output)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

extension View {
    /// Copy helper shared by every tool.
    func copyToPasteboard(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }
}

// MARK: - 流式布局

/// 把子视图按行平铺，一行放不下就自动换行。
///
/// 用于「操作选择」这类项数多、宽度不定的场景：竖排会占掉半屏，
/// 下拉又要展开才能看见全部，横排 chip 一眼可见且只占一两行。
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6
    var alignment: HorizontalAlignment = .leading
    /// 需要换行时是否把各项均分到各行，避免最后一行只剩一个。
    var balanced: Bool = true

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = arrange(subviews: subviews, maxWidth: maxWidth)
        let height = rows.reduce(0) { $0 + $1.height } + CGFloat(max(0, rows.count - 1)) * lineSpacing
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: min(width, maxWidth == .infinity ? width : maxWidth), height: height)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let rows = arrange(subviews: subviews, maxWidth: bounds.width)
        var y = bounds.minY
        for row in rows {
            var x: CGFloat
            switch alignment {
            case .center: x = bounds.minX + (bounds.width - row.width) / 2
            case .trailing: x = bounds.maxX - row.width
            default: x = bounds.minX
            }
            for item in row.items {
                item.subview.place(
                    at: CGPoint(x: x, y: y + (row.height - item.size.height) / 2),
                    proposal: ProposedViewSize(item.size)
                )
                x += item.size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Item {
        let subview: LayoutSubview
        let size: CGSize
    }

    private struct Row {
        var items: [Item] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        let greedy = greedyRows(subviews: subviews, maxWidth: maxWidth)
        guard greedy.count > 1, balanced else { return greedy }

        // 贪心换行常留下「最后一行只剩一个」的孤行——13 个选项分两行时
        // 变成 12 + 1，那个孤零零的胶囊看着像没做完。这里按行数均分，
        // 前提是每行宽度都放得下；放不下就退回贪心结果。
        let perRow = Int(ceil(Double(subviews.count) / Double(greedy.count)))
        var balancedRows: [Row] = []
        var row = Row()

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let needed = row.items.isEmpty ? size.width : row.width + spacing + size.width
            let isFull = row.items.count >= perRow
            if (isFull || needed > maxWidth), !row.items.isEmpty {
                balancedRows.append(row)
                row = Row(items: [Item(subview: subview, size: size)], width: size.width, height: size.height)
            } else {
                row.width = needed
                row.height = max(row.height, size.height)
                row.items.append(Item(subview: subview, size: size))
            }
        }
        if !row.items.isEmpty { balancedRows.append(row) }

        // 均分后行数变多了（说明某行超宽被强制拆开），不划算，用贪心。
        return balancedRows.count <= greedy.count ? balancedRows : greedy
    }

    private func greedyRows(subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let needed = row.items.isEmpty ? size.width : row.width + spacing + size.width
            if needed > maxWidth, !row.items.isEmpty {
                rows.append(row)
                row = Row(items: [Item(subview: subview, size: size)], width: size.width, height: size.height)
            } else {
                row.width = needed
                row.height = max(row.height, size.height)
                row.items.append(Item(subview: subview, size: size))
            }
        }

        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}

/// 可选中的小胶囊，用来替代下拉菜单里的单个选项。
///
/// 选中态用强调色填充 + 白字，未选中是极淡填充 + 次要文字，
/// 和 `StatChip` 同一套视觉语言，不额外引入装饰。
struct ChipToggle: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                // 字号 11、左右内边距 8：13 个 chip 能在一行内放下，
                // 再大一点「文本统计」就会被挤到下一行，多占一整行高度。
                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.white : (hovering ? Color.primary : Color.secondary))
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isSelected ? Color.accentColor : Theme.hoverFill)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(title)
    }
}
