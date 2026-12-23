import SwiftUI
import AppKit

/// 取色 / 色板 / 两色对比。
///
/// 原来的颜色页只是「输入一个 HEX，看它各种格式」，取色是个附带的小按钮。
/// 实际使用顺序恰好相反：先取色，取一批，再比较。所以页面改成
/// 以色板为中心——每次取色都进色板，点色块选中，选两个自动出对比。
struct ColorToolView: View {
    struct Swatch: Identifiable, Equatable {
        let id: UUID
        var hex: String

        init(hex: String) {
            self.id = UUID()
            self.hex = hex
        }
    }

    /// 两个色块的选中上限。第三个被选中时，最早的自动退出。
    private static let maxSelection = 2

    @State private var swatches: [Swatch] = []
    /// 按点击先后排序，决定对比时谁在左谁在右。
    @State private var selected: [UUID] = []
    @State private var draftHex = ""
    @State private var addError: String?

    // MARK: - 派生

    private var selectedSwatches: [Swatch] {
        selected.compactMap { id in swatches.first { $0.id == id } }
    }

    private var comparePair: (a: Swatch, b: Swatch)? {
        guard selected.count == 2 else { return nil }
        let items = selectedSwatches
        guard items.count == 2 else { return nil }
        return (items[0], items[1])
    }

    private var singleSwatch: Swatch? {
        selected.count == 1 ? selectedSwatches.first : nil
    }

    // MARK: - Body

    var body: some View {
        ToolScaffold {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    if let addError {
                        InlineError(message: addError)
                    }

                    paletteCard

                    if let pair = comparePair {
                        comparisonCard(pair)
                    } else if let single = singleSwatch {
                        detailCard(single)
                    } else {
                        hintCard
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } controls: {
            OptionBar {
                ActionButton(
                    symbol: "eyedropper",
                    title: "屏幕取色",
                    style: .prominent,
                    help: "取一个颜色加入色板（⌘⇧P）"
                ) {
                    pickColor()
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])

                ActionButton(symbol: "doc.on.clipboard", title: "读剪贴板", help: "把剪贴板里的颜色加入色板") {
                    pasteFromClipboard()
                }

                Divider().frame(height: 26)

                Text("色板 \(swatches.count) 色")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()

                if !selected.isEmpty {
                    Text("已选 \(selected.count)/\(Self.maxSelection)")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }

                Spacer(minLength: 0)

                Text(selected.count == 1 ? "再选一个色块即可对比" : "点色块选中，选两个对比")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)

                if !swatches.isEmpty {
                    ActionButton(symbol: "trash", title: "清空", help: "清空整个色板") {
                        swatches = []
                        selected = []
                    }
                }
            }
        }
        .onAppear(perform: seedIfNeeded)
    }

    // MARK: - 色板

    private var paletteCard: some View {
        PaneBox(
            "色板",
            headerAccessory: AnyView(
                HStack(spacing: 6) {
                    TextField("粘贴或输入 #RRGGBB", text: $draftHex)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(width: 150)
                        .onSubmit { addDraft() }
                    ActionButton(symbol: "plus", title: "添加", help: "把输入的颜色加入色板") {
                        addDraft()
                    }
                }
            ),
            fitsContent: true
        ) {
            VStack(alignment: .leading, spacing: 10) {
                if swatches.isEmpty {
                    Text("还没有颜色。点上方「屏幕取色」开始，一次取一个，取多少都可以。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                        .padding(.vertical, 22)
                        .frame(maxWidth: .infinity, alignment: .center)
                } else {
                    FlowLayout(spacing: 8, lineSpacing: 8) {
                        ForEach(swatches) { swatch in
                            swatchTile(swatch)
                        }
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func swatchTile(_ swatch: Swatch) -> some View {
        let rgba = ColorMath.parse(swatch.hex) ?? ColorMath.RGBA(r: 0, g: 0, b: 0, a: 1)
        let isSelected = selected.contains(swatch.id)
        let order = selected.firstIndex(of: swatch.id)
        // 浅色块上用深字，深色块上用白字，保证 HEX 永远读得清。
        let textColor: Color = ColorMath.relativeLuminance(rgba) > 0.55 ? .black : .white

        return Button {
            toggleSelection(swatch.id)
        } label: {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(red: rgba.r, green: rgba.g, blue: rgba.b))
                    .opacity(rgba.a)

                Text(swatch.hex)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(textColor)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(textColor.opacity(0.16))
                    )
                    .padding(6)
            }
            .frame(width: 108, height: 72)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 3)
            )
            .overlay(alignment: .topTrailing) {
                if let order {
                    Text("\(order + 1)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 17, height: 17)
                        .background(Circle().fill(Color.accentColor))
                        .padding(5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(isSelected ? "取消选中" : "选中用于对比")
        .contextMenu {
            Button("复制 HEX") { copyToPasteboard(swatch.hex) }
            Button("移除") { remove(swatch.id) }
        }
    }

    private var hintCard: some View {
        PaneBox("对比", fitsContent: true) {
            VStack(spacing: 8) {
                Image(systemName: "rectangle.split.2x1")
                    .font(.system(size: 22))
                    .foregroundStyle(.tertiary)
                Text(selected.isEmpty ? "选中一个色块查看格式，选中两个开始对比" : "已选 1 个，再点一个色块")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Text("对比会给出 CIE76 色差、WCAG 对比度、通道差和中间混合色。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 26)
        }
    }

    // MARK: - 单色详情

    private func detailCard(_ swatch: Swatch) -> some View {
        let rgba = ColorMath.parse(swatch.hex) ?? ColorMath.RGBA(r: 0, g: 0, b: 0, a: 1)
        return PaneBox(
            "颜色详情",
            headerAccessory: AnyView(
                HStack(spacing: 6) {
                    CopyButton(value: swatch.hex, help: "复制 HEX", title: "复制")
                    ActionButton(symbol: "xmark", title: "取消选中") {
                        selected = []
                    }
                }
            ),
            fitsContent: true
        ) {
            VStack(spacing: 0) {
                detailRow("HEX", ColorMath.hex(rgba))
                detailRow("HEX (含 alpha)", ColorMath.hex(rgba, includeAlpha: true))
                detailRow("RGB", "rgb(\(rgba.r255), \(rgba.g255), \(rgba.b255))")
                detailRow("RGBA", "rgba(\(rgba.r255), \(rgba.g255), \(rgba.b255), \(String(format: "%.2f", rgba.a)))")
                detailRow("HSL", hslText(rgba))
                detailRow("HSB", hsbText(rgba))
                detailRow("Lab", labText(rgba))
                detailRow("SwiftUI", "Color(red: \(String(format: "%.3f", rgba.r)), green: \(String(format: "%.3f", rgba.g)), blue: \(String(format: "%.3f", rgba.b)))")
                detailRow("NSColor", "NSColor(srgbRed: \(String(format: "%.3f", rgba.r)), green: \(String(format: "%.3f", rgba.g)), blue: \(String(format: "%.3f", rgba.b)), alpha: \(String(format: "%.2f", rgba.a)))")
            }
        }
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 128, alignment: .leading)
            Text(value)
                .font(.system(size: 11.5, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            // 行内复制保持小图标：一行一个，换成文字按钮会把表格撑开。
            PaneButton(symbol: "doc.on.doc", help: "复制\(label)") {
                copyToPasteboard(value)
            }
        }
        .padding(.vertical, 5)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.hairline).frame(height: 1)
        }
    }

    private func hslText(_ rgba: ColorMath.RGBA) -> String {
        let hsl = ColorMath.hsl(rgba)
        return "hsl(\(Int((hsl.h * 360).rounded())), \(Int((hsl.s * 100).rounded()))%, \(Int((hsl.l * 100).rounded()))%)"
    }

    private func hsbText(_ rgba: ColorMath.RGBA) -> String {
        let hsb = ColorMath.hsb(rgba)
        return "\(Int((hsb.h * 360).rounded()))°, \(Int((hsb.s * 100).rounded()))%, \(Int((hsb.b * 100).rounded()))%"
    }

    private func labText(_ rgba: ColorMath.RGBA) -> String {
        let lab = ColorMath.lab(rgba)
        return String(format: "L* %.1f  a* %.1f  b* %.1f", lab.l, lab.a, lab.b)
    }

    // MARK: - 两色对比

    private func comparisonCard(_ pair: (a: Swatch, b: Swatch)) -> some View {
        let a = ColorMath.parse(pair.a.hex) ?? ColorMath.RGBA(r: 0, g: 0, b: 0, a: 1)
        let b = ColorMath.parse(pair.b.hex) ?? ColorMath.RGBA(r: 0, g: 0, b: 0, a: 1)
        let deltaE = ColorMath.deltaE76(a, b)
        let ratio = ColorMath.contrastRatio(a, b)
        let delta = ColorMath.channelDelta(a, b)
        let mixed = ColorMath.RGBA(
            r: (a.r + b.r) / 2,
            g: (a.g + b.g) / 2,
            b: (a.b + b.b) / 2,
            a: 1
        )

        return PaneBox(
            "对比",
            headerAccessory: AnyView(
                HStack(spacing: 6) {
                    ActionButton(symbol: "arrow.left.arrow.right", title: "交换", help: "交换左右颜色") {
                        if selected.count == 2 { selected.swapAt(0, 1) }
                    }
                    CopyButton(
                        value: "\(pair.a.hex) → \(pair.b.hex)",
                        help: "复制两个 HEX",
                        title: "复制 HEX"
                    )
                    ActionButton(symbol: "xmark", title: "取消选中") {
                        selected = []
                    }
                }
            ),
            fitsContent: true
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    bigSwatch(pair.a.hex, rgba: a, tag: "左")
                    bigSwatch(pair.b.hex, rgba: b, tag: "右")
                }

                // 渐变过渡条：两色的连续性一眼可见，比单纯并排更有信息量。
                VStack(alignment: .leading, spacing: 4) {
                    Text("过渡")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.tertiary)
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: a.r, green: a.g, blue: a.b),
                                    Color(red: b.r, green: b.g, blue: b.b)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(height: 22)
                }

                VStack(spacing: 0) {
                    metricRow(
                        "色差 ΔE (CIE76)",
                        String(format: "%.1f", deltaE),
                        ColorMath.describe(deltaE: deltaE),
                        tint: deltaE < 2.3 ? .orange : .secondary
                    )
                    metricRow(
                        "对比度 (WCAG)",
                        String(format: "%.2f:1", ratio),
                        ColorMath.wcagLevel(ratio: ratio),
                        tint: ratio >= 4.5 ? .green : (ratio >= 3 ? .orange : .red)
                    )
                    metricRow("R 差", signed(delta.r), "右 − 左", monospaced: true)
                    metricRow("G 差", signed(delta.g), "右 − 左", monospaced: true)
                    metricRow("B 差", signed(delta.b), "右 − 左", monospaced: true)
                    metricRow("中间混合色", ColorMath.hex(mixed), "50 / 50 平均", monospaced: true)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func bigSwatch(_ hex: String, rgba: ColorMath.RGBA, tag: String) -> some View {
        // 详情里用深/浅字保证可读；HEX 是这页最常被复制的内容，必须清晰。
        let textColor: Color = ColorMath.relativeLuminance(rgba) > 0.55 ? .black : .white
        return VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(red: rgba.r, green: rgba.g, blue: rgba.b))
                VStack(alignment: .leading, spacing: 2) {
                    Text(tag)
                        .font(.system(size: 9.5, weight: .semibold))
                        .opacity(0.8)
                    Text(hex)
                        .font(.system(size: 15, weight: .semibold, design: .monospaced))
                }
                .foregroundStyle(textColor)
                .padding(10)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 96)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )

            Text("rgb(\(rgba.r255), \(rgba.g255), \(rgba.b255))")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }

    private func metricRow(
        _ label: String,
        _ value: String,
        _ note: String,
        tint: Color = .secondary,
        monospaced: Bool = false
    ) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 148, alignment: .leading)
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: monospaced ? .monospaced : .default))
                .foregroundStyle(tint)
                .monospacedDigit()
            Text(note)
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 5)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.hairline).frame(height: 1)
        }
    }

    private func signed(_ value: Int) -> String {
        value > 0 ? "+\(value)" : "\(value)"
    }

    // MARK: - 行为

    private func toggleSelection(_ id: UUID) {
        if let index = selected.firstIndex(of: id) {
            selected.remove(at: index)
        } else {
            selected.append(id)
            // 第三个被点中时，最早那个自动退出，避免出现「选了三个但只比两个」的歧义。
            if selected.count > Self.maxSelection {
                selected.removeFirst()
            }
        }
    }

    private func remove(_ id: UUID) {
        swatches.removeAll { $0.id == id }
        selected.removeAll { $0 == id }
    }

    private func addSwatch(hex raw: String) {
        guard let rgba = ColorMath.parse(raw) else {
            addError = "不是合法的颜色值，支持 #RGB / #RRGGBB / #RRGGBBAA"
            return
        }
        addError = nil
        let normalized = ColorMath.hex(rgba)

        // 已在色板里就只选中，不重复添加——重复色块会让对比失去意义。
        if let existing = swatches.first(where: { $0.hex == normalized }) {
            if !selected.contains(existing.id) { toggleSelection(existing.id) }
            return
        }

        let swatch = Swatch(hex: normalized)
        swatches.append(swatch)
        if selected.count < Self.maxSelection {
            selected.append(swatch.id)
        }
    }

    private func addDraft() {
        addSwatch(hex: draftHex)
        if addError == nil { draftHex = "" }
    }

    private func pasteFromClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string) else {
            addError = "剪贴板里没有文本"
            return
        }
        addSwatch(hex: text)
    }

    private func pickColor() {
        addError = nil
        let sampler = NSColorSampler()
        sampler.show { picked in
            DispatchQueue.main.async {
                guard let picked else { return }
                addSwatch(hex: Self.hexString(from: picked))
            }
        }
    }

    static func hexString(from color: NSColor, includeAlpha: Bool = false) -> String {
        guard let rgb = color.usingColorSpace(.sRGB) else { return "#000000" }
        let rgba = ColorMath.RGBA(
            r: rgb.redComponent,
            g: rgb.greenComponent,
            b: rgb.blueComponent,
            a: rgb.alphaComponent
        )
        return ColorMath.hex(rgba, includeAlpha: includeAlpha)
    }

    // MARK: - 截图种子

    /// `DEVTOYS_COLOR_SEED="#3B82F6,#EF4444"` 填充色板；
    /// `DEVTOYS_COLOR_COMPARE=1` 选中前两个直接进入对比态。
    ///
    /// 种子逻辑放在 `onAppear` 而不是 `init`：SwiftUI 会为同一页面创建多个
    /// 视图实例，`init` 可能作用在最终没上屏的那个上，截图会全空。
    private func seedIfNeeded() {
        guard swatches.isEmpty else { return }
        let env = ProcessInfo.processInfo.environment

        // 明确的空色板开关。空字符串不能表达这个意图——那会掉进下面的
        // 默认种子分支，截出来的「空态」其实是三个色块。
        if env["DEVTOYS_COLOR_EMPTY"] == "1" { return }

        if let raw = env["DEVTOYS_COLOR_SEED"], !raw.isEmpty {
            for item in raw.split(separator: ",").map(String.init) {
                if let rgba = ColorMath.parse(item) {
                    swatches.append(Swatch(hex: ColorMath.hex(rgba)))
                }
            }
        }

        // 默认给三个色并选中前两个：一打开就能看到「多色 + 对比」是什么样，
        // 空色板对一个工具页来说太冷清。
        if swatches.isEmpty {
            swatches = ["#3B82F6", "#EF4444", "#22C55E"].map { Swatch(hex: $0) }
        }

        selected = swatches.prefix(Self.maxSelection).map(\.id)
    }
}
