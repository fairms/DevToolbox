import SwiftUI

@main
struct DevToolboxApp: App {
    init() {
        if CommandLine.arguments.contains("--selftest") {
            SelfTest.run()
        }

        // 真实文件走一遍「xlsx → SheetTable → docx」，把解析摘要打到 stdout。
        // 界面里的载入/导出都挂在 NSSavePanel 上，从命令行驱动不了；
        // 这个入口专门用来验收解析与生成的一致性。
        if let index = CommandLine.arguments.firstIndex(of: "--e2w"),
           CommandLine.arguments.count > index + 2 {
            let input = CommandLine.arguments[index + 1]
            let output = CommandLine.arguments[index + 2]
            ExcelToWordCLI.run(input: input, output: output)
            exit(0)
        }

        if let index = CommandLine.arguments.firstIndex(of: "--snapshot"),
           CommandLine.arguments.count > index + 1 {
            let directory = CommandLine.arguments[index + 1]
            let width = doubleValue(for: "--width").map { CGFloat($0) } ?? 1000
            let height = doubleValue(for: "--height").map { CGFloat($0) } ?? 680
            MainActor.assumeIsolated {
                Snapshots.renderAll(to: directory, width: width, height: height)
            }
        }

        // Render the *actual* window the user sees: a real ordered-front
        // NSWindow, captured from inside the process. No screen-recording or
        // accessibility permission is needed, and NavigationSplitView gets the
        // real window context an off-screen hosting view cannot provide.
        if let index = CommandLine.arguments.firstIndex(of: "--live-shot"),
           CommandLine.arguments.count > index + 1 {
            let path = CommandLine.arguments[index + 1]
            let tool = stringValue(for: "--tool") ?? "uuid"
            let width = doubleValue(for: "--width").map { CGFloat($0) } ?? 1400
            let height = doubleValue(for: "--height").map { CGFloat($0) } ?? 900
            let lines = doubleValue(for: "--select-lines").map { Int($0) } ?? 0
            MainActor.assumeIsolated {
                LiveShot.capture(
                    to: path,
                    tool: tool,
                    width: width,
                    height: height,
                    selectLineCount: lines
                )
            }
        }
    }

    private func doubleValue(for flag: String) -> Double? {
        guard let index = CommandLine.arguments.firstIndex(of: flag),
              CommandLine.arguments.count > index + 1 else { return nil }
        return Double(CommandLine.arguments[index + 1])
    }

    private func stringValue(for flag: String) -> String? {
        guard let index = CommandLine.arguments.firstIndex(of: flag),
              CommandLine.arguments.count > index + 1 else { return nil }
        return CommandLine.arguments[index + 1]
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .frame(minWidth: 900, minHeight: 620)
        }
        // The unified toolbar is what Liquid Glass is painted on. Do not
        // substitute a hand-drawn header: it would ignore the system's
        // Clear / Frosted appearance preference.
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}

/// Favourites persisted across launches.
final class FavoritesStore: ObservableObject {
    private static let key = "favoriteToolIDs"

    @Published private(set) var ids: Set<String>

    init() {
        let stored = UserDefaults.standard.stringArray(forKey: Self.key) ?? []
        ids = Set(stored)
    }

    func isFavorite(_ id: String) -> Bool { ids.contains(id) }

    func toggle(_ id: String) {
        if ids.contains(id) {
            ids.remove(id)
        } else {
            ids.insert(id)
        }
        UserDefaults.standard.set(Array(ids), forKey: Self.key)
    }
}

struct RootView: View {
    @State private var selection: String?
    @State private var query = ""
    @StateObject private var favorites = FavoritesStore()
    /// 已经打开过的工具页。它们常驻视图树，只靠 `opacity` 切换可见性，
    /// 因此切走再切回时各自的 `@State` 输入不会被清空。
    @State private var visited: Set<String>

    init(initialTool: String = "json") {
        _selection = State(initialValue: initialTool)
        _visited = State(initialValue: [initialTool])
    }

    private var currentID: String { selection ?? "json" }

    private var current: ToolDescriptor {
        ToolRegistry.descriptor(for: currentID)
    }

    var body: some View {
        NavigationSplitView {
            Sidebar(selection: $selection, query: $query, favorites: favorites)
                // 侧边栏宽度限制：最小 220，最大 285（逻辑点）。
                // Retina 屏 2x 渲染，视觉上对应 440–570 物理像素。
                .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 285)
        } detail: {
            // 每个访问过的工具页都留在这里，切换只改 opacity / disabled，
            // 不销毁视图，`@State` 里的内容得以保留。
            //
            // 注意：这里绝对不能加 `.id(currentID)`，也不能用 if/switch
            // 条件分支——两者都会让 SwiftUI 销毁旧视图、重建新视图，
            // 输入内容随即清空，正是之前切页丢数据的根因。
            ZStack {
                ForEach(ToolRegistry.visitedDescriptors(visited)) { descriptor in
                    let active = descriptor.id == currentID
                    descriptor.makeView()
                        .opacity(active ? 1 : 0)
                        // 隐藏页必须彻底退出命中测试。`.disabled` 只约束
                        // SwiftUI 控件，对 NSTextView 这类 NSViewRepresentable
                        // 并不保证生效，透明层仍可能截走点击。
                        .allowsHitTesting(active)
                        .disabled(!active)
                        .accessibilityHidden(!active)
                        // `.opacity(0)` 只影响渲染，不改底层 NSView 的
                        // alphaValue，隐藏页里的 NSTextView 会一直向窗口注册
                        // I-beam 光标区——表现为整个界面空白处都是文本光标。
                        // 把激活状态传下去，让 AppKit 层用真正的 isHidden 退出。
                        .environment(\.pageActive, active)
                        .zIndex(active ? 1 : 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(current.metadata.name)
        }
        // Everything outside the three panel cards is one continuous surface.
        .background(Theme.workspace)
        .onChange(of: selection) { _, newValue in
            // 切页时主动交出键盘焦点。否则焦点可能留在刚被隐藏那一页的
            // NSTextView 上，出现"在新页面打字、字却进了旧页面"。
            NSApp.keyWindow?.makeFirstResponder(nil)
            markVisited(newValue ?? "json")
        }
        .onAppear {
            markVisited(currentID)
            runToolSequenceIfRequested()
        }
    }

    private func markVisited(_ id: String) {
        guard !visited.contains(id) else { return }
        visited.insert(id)
    }

    /// 仅供自动化验证：`DEVTOYS_TOOL_SEQUENCE="diff,uuid,diff"` 时按序切换。
    ///
    /// 切页保留输入属于 SwiftUI 框架行为，单页截图证明不了，必须真实地
    /// 走一遍 selection 变更。该钩子只在环境变量存在时生效，正常启动
    /// 完全不受影响。
    private func runToolSequenceIfRequested() {
        guard let raw = ProcessInfo.processInfo.environment["DEVTOYS_TOOL_SEQUENCE"] else { return }
        let steps = raw.split(separator: ",").map(String.init).filter { !$0.isEmpty }
        guard steps.count > 1 else { return }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            for step in steps.dropFirst() {
                selection = step
                markVisited(step)
                try? await Task.sleep(nanoseconds: 450_000_000)
            }
        }
    }
}
