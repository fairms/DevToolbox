import AppKit
import SwiftUI

/// Captures the real, on-screen window from inside the process.
///
/// The off-screen `NSHostingView` path in `Snapshots` cannot lay out
/// `NavigationSplitView` columns faithfully, and macOS blocks System Events /
/// screen capture without permissions we do not have. Creating an actual
/// `NSWindow`, ordering it front, and asking its own view hierarchy to draw
/// itself needs no permission and reflects what the user really sees.
enum LiveShot {
    /// Recursively collect every `NSTextView` in the hierarchy. The sidebar's
    /// search field is an `NSTextField`, but other panes can hold their own text
    /// views, so pick the one with the most content rather than the first hit.
    private static func collectTextViews(in view: NSView, into result: inout [NSTextView]) {
        if let textView = view as? NSTextView {
            result.append(textView)
        }
        for subview in view.subviews {
            collectTextViews(in: subview, into: &result)
        }
    }

    /// Select whole lines from the top of the text view, returning how many were
    /// selected. The selection change fires `textViewDidChangeSelection`, which
    /// is exactly the path a real drag takes.
    @discardableResult
    private static func selectLines(_ count: Int, in textView: NSTextView) -> Int {
        let string = textView.string as NSString
        guard string.length > 0 else { return 0 }

        var index = 0
        var seen = 0
        while index < string.length && seen < count {
            if string.character(at: index) == 10 { seen += 1 }
            index += 1
        }

        textView.setSelectedRange(NSRange(location: 0, length: index))
        let selected = string.substring(to: index)
        return selected.split(separator: "\n", omittingEmptySubsequences: true).count
    }

    /// 递归打印真实视图树里的分栏宽度与列表行数。
    /// `cacheDisplay` 抓不到系统玻璃材质的侧边栏（历史基线截图同样是空的），
    /// 所以列宽、行数这类约束只能靠读视图树来验证。
    private static func dumpLayout(in root: NSView) {
        var splitCount = 0
        var tableCount = 0
        var textCount = 0

        let scale = root.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 0
        print("[布局] 屏幕缩放 backingScaleFactor = \(scale)")
        // 窗口标题就是当前工具的 navigationTitle，用它判断切页是否真的发生了。
        print("[布局] 窗口标题 = 「\(root.window?.title ?? "")」")

        func walk(_ view: NSView) {
            // NSTextView 是 CodeEditor 的真实承载者。打印字符数和开头内容，
            // 就能判断输入是否被保留，不必依赖截图肉眼比对。
            if let textView = view as? NSTextView {
                let content = textView.string
                let flat = content
                    .replacingOccurrences(of: "\n", with: " ⏎ ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let clipped = flat.count > 70 ? String(flat.prefix(70)) + "…" : flat
                var effectiveAlpha: CGFloat = 1
                var hiddenAncestor = false
                var node: NSView? = textView
                while let v = node {
                    effectiveAlpha = min(effectiveAlpha, v.alphaValue)
                    if v.isHidden { hiddenAncestor = true }
                    node = v.superview
                }
                print("[布局] NSTextView #\(textCount): 字符数 \(content.count), 可编辑 \(textView.isEditable), 可选中 \(textView.isSelectable), 自身isHidden \(textView.isHidden), 祖先有hidden \(hiddenAncestor), 祖先最小alpha \(effectiveAlpha)")
                if hiddenAncestor || effectiveAlpha < 0.5 {
                    print("[布局]   -> 属于隐藏页（isHidden 或 alpha≈0），不注册光标区")
                }
                textCount += 1
            }
            if let split = view as? NSSplitView {
                let widths = split.arrangedSubviews.map { Int($0.frame.width.rounded()) }
                print("[布局] NSSplitView #\(splitCount) 分栏宽度(点): \(widths)  总宽(点): \(Int(split.frame.width.rounded()))")
                for (index, pane) in split.arrangedSubviews.enumerated() {
                    let constraints = pane.constraints
                        .filter { $0.firstAttribute == .width || $0.secondAttribute == .width }
                        .map { "\($0.relation == .greaterThanOrEqual ? ">=" : ($0.relation == .lessThanOrEqual ? "<=" : "=="))\(Int($0.constant))" }
                    let px = Int(pane.frame.width.rounded() * scale)
                    print("[布局]   栏 \(index): 宽 \(Int(pane.frame.width.rounded())) 点 = \(px) 物理像素, 约束 \(constraints)")
                }
                splitCount += 1
            }
            if let table = view as? NSTableView {
                print("[布局] NSTableView #\(tableCount) 行数: \(table.numberOfRows)  宽: \(Int(table.frame.width.rounded()))")
                tableCount += 1
            }
            for subview in view.subviews { walk(subview) }
        }

        walk(root)
        if splitCount == 0 { print("[布局] 未找到 NSSplitView") }
        if tableCount == 0 { print("[布局] 未找到 NSTableView") }
        print("[布局] App 是否激活: \(NSApp.isActive)")

        if let responder = root.window?.firstResponder {
            let owner = responder is NSTextView ? "NSTextView(隐藏页风险)" : String(describing: type(of: responder))
            print("[布局] firstResponder = \(owner)")
        } else {
            print("[布局] firstResponder = nil")
        }
    }

    @MainActor
    static func capture(
        to path: String,
        tool: String,
        width: CGFloat,
        height: CGFloat,
        selectLineCount: Int = 0
    ) -> Never {
        // `NSApp` is an implicitly-unwrapped optional that is still nil during
        // `App.init`; touching it directly traps with SIGTRAP (exit 133).
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let root = RootView(initialTool: tool)
            .frame(width: width, height: height)

        let hosting = NSHostingView(rootView: root)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "DevToolbox"
        window.toolbarStyle = .unified
        window.titlebarAppearsTransparent = true
        window.contentView = hosting

        // 截图窗口绝不能打扰用户，但又必须让 SwiftUI 真正完成布局。
        // 几个已验证的死路：
        //   · 挪到屏幕外   —— 窗口不在任何屏幕上，List(NSTableView) 不创建行；
        //   · alphaValue=0 —— AppKit 视为不可见，同样不创建行；
        //   · 桌面层级      —— 被桌面遮挡，仍不创建行。
        // 可行方案：窗口留在屏幕内、正常层级（List 正常布局），但
        //   1) alphaValue = 0.01 —— 视觉上完全看不出来，又不算“不可见”；
        //   2) 不 makeKey、不 activate —— 不抢键盘焦点，干扰不到正在输入的内容；
        //   3) 不接收鼠标、不进窗口菜单/⌘` 循环 —— 点不到也切不到。
        window.alphaValue = 0.01
        window.collectionBehavior = [.stationary, .ignoresCycle]
        window.ignoresMouseEvents = true
        window.isMovable = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.isExcludedFromWindowsMenu = true
        window.center()
        // orderBack：只插到所有普通窗口之后，永远不盖住用户正在看的窗口。
        // 配合 alpha=0.01，连"桌面层"都看不到它；同时窗口仍算可见，
        // List(NSTableView) 会正常创建行（实测 27 行），cacheDisplay 才能抓到内容。
        window.orderBack(nil)

        // Let SwiftUI lay out, then give the runloop a few turns so async
        // state (initial UUID generation, list sizing) settles.
        for _ in 0..<30 {
            window.layoutIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.04))
        }
        hosting.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))

        // 切页序列是异步跑的，等它彻底结束后再抓图，否则截到中途状态。
        if let raw = ProcessInfo.processInfo.environment["DEVTOYS_TOOL_SEQUENCE"] {
            let steps = raw.split(separator: ",").filter { !$0.isEmpty }.count
            let budget = 0.35 + Double(max(steps - 1, 0)) * 0.45 + 0.6
            RunLoop.current.run(until: Date().addingTimeInterval(budget))
            hosting.layoutSubtreeIfNeeded()
        }

        if CommandLine.arguments.contains("--dump-layout") {
            dumpLayout(in: hosting)
        }

        // Drive a real selection when asked. `setSelectedRange` fires
        // `textViewDidChangeSelection`, the same callback a mouse drag hits, so
        // this exercises the copy-selection path rather than faking its output.
        if selectLineCount > 0 {
            var textViews: [NSTextView] = []
            collectTextViews(in: hosting, into: &textViews)
            if let target = textViews.max(by: { $0.string.count < $1.string.count }) {
                let selected = Self.selectLines(selectLineCount, in: target)
                print("程序化选中 \(selected) 行（文本总长 \(target.string.count) 字符）")
                for _ in 0..<12 {
                    window.layoutIfNeeded()
                    RunLoop.current.run(until: Date().addingTimeInterval(0.03))
                }
            } else {
                print("未找到 NSTextView，无法执行选择")
            }
        }

        // `contentView.superview` is the theme frame, so the titlebar and
        // unified toolbar (the part painted with Liquid Glass) are included.
        let target: NSView = window.contentView?.superview ?? hosting
        target.layoutSubtreeIfNeeded()

        guard let representation = target.bitmapImageRepForCachingDisplay(in: target.bounds) else {
            FileHandle.standardError.write(Data("无法创建位图\n".utf8))
            exit(1)
        }
        target.cacheDisplay(in: target.bounds, to: representation)

        guard let png = representation.representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write(Data("无法编码 PNG\n".utf8))
            exit(1)
        }

        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        do {
            try png.write(to: url)
            print("已写入真实窗口截图：\(path)  (\(Int(representation.pixelsWide))x\(Int(representation.pixelsHigh)))")
        } catch {
            FileHandle.standardError.write(Data("写入失败：\(error.localizedDescription)\n".utf8))
            exit(1)
        }

        window.orderOut(nil)
        exit(0)
    }
}
