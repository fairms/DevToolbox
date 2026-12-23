import SwiftUI

// MARK: - Lorem Ipsum

struct LoremToolView: View {
    private enum Unit: String, CaseIterable {
        case words = "单词"
        case sentences = "句子"
        case paragraphs = "段落"
    }

    @State private var unit: Unit = .paragraphs
    @State private var count = 3
    @State private var wrapHTML = false
    @State private var output = ""

    private static let vocabulary = """
    lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod tempor \
    incididunt ut labore et dolore magna aliqua enim ad minim veniam quis nostrud \
    exercitation ullamco laboris nisi aliquip ex ea commodo consequat duis aute \
    irure in reprehenderit voluptate velit esse cillum eu fugiat nulla pariatur \
    excepteur sint occaecat cupidatat non proident sunt culpa qui officia deserunt \
    mollit anim id est laborum
    """.split(separator: " ").map(String.init)

    private func makeBody() -> String {
        switch unit {
        case .words:
            return (0..<max(1, count))
                .map { _ in Self.vocabulary.randomElement()! }
                .joined(separator: " ")
        case .sentences:
            return (0..<max(1, count)).map { _ in sentence() }.joined(separator: " ")
        case .paragraphs:
            return (0..<max(1, count)).map { _ in
                (0..<Int.random(in: 3...6)).map { _ in sentence() }.joined(separator: " ")
            }.joined(separator: "\n\n")
        }
    }

    private func regenerate() {
        let body = makeBody()
        guard wrapHTML else {
            output = body
            return
        }
        if unit == .paragraphs {
            output = body
                .components(separatedBy: "\n\n")
                .map { "<p>\($0)</p>" }
                .joined(separator: "\n")
        } else {
            output = "<p>\(body)</p>"
        }
    }

    private func sentence() -> String {
        let words = (0..<Int.random(in: 6...14)).map { _ in Self.vocabulary.randomElement()! }
        let body = words.joined(separator: " ")
        return body.prefix(1).uppercased() + body.dropFirst() + "."
    }

    var body: some View {
        ToolScaffold {
            PaneBox("结果", headerAccessory: AnyView(CopyButton(value: output, title: "复制"))) {
                CodeEditor(text: .constant(output), isEditable: false)
            }
        } controls: {
            OptionBar {
                Picker("", selection: $unit) {
                    ForEach(Unit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)

                Stepper("数量 \(count)", value: $count, in: 1...50)
                    .frame(width: 120)

                Toggle("包 HTML", isOn: $wrapHTML).toggleStyle(.checkbox)

                StatChip(label: "字符", value: "\(output.count)")

                Button("重新生成") { regenerate() }
                    .keyboardShortcut("r", modifiers: .command)
            }
        }
        .onAppear {
            if output.isEmpty { regenerate() }
        }
        .onChange(of: unit) { _, _ in regenerate() }
        .onChange(of: count) { _, _ in regenerate() }
        .onChange(of: wrapHTML) { _, _ in regenerate() }
    }
}

// MARK: - Diff

/// 逐行对齐 + 行内 token 级高亮的文本对比。
///
/// 三档粒度：字符 / 单词 / 行。前两档先按行做 LCS 对齐，再把配对的
/// 「删除行 ↔ 新增行」在行内做第二次 LCS，只高亮真正变化的片段；
/// 「行」档则整行染色。这样比单纯整行红绿精确得多。
struct DiffToolView: View {
    private enum DiffMode: String, CaseIterable {
        case characters = "字符"
        case words = "单词"
        case lines = "行"
    }

    private enum Side {
        case original
        case modified
    }

    @State private var original = ""
    @State private var modified = ""
    @State private var originalFileName: String?
    @State private var modifiedFileName: String?
    @State private var loadError: String?
    @State private var originalTargeted = false
    @State private var modifiedTargeted = false
    @State private var showOriginalImporter = false
    @State private var showModifiedImporter = false
    @State private var mode: DiffMode = .words
    @State private var ignoreWhitespace = false

    @State private var rows: [Row] = []
    @State private var addedCount = 0
    @State private var removedCount = 0
    @State private var similarity = 0

    @Environment(\.colorScheme) private var colorScheme

    /// 仅用于截图验证：`DEVTOYS_DIFF_DEMO=1` 时在首次 `onAppear` 填入示例文本。
    ///
    /// 故意不用 `init` 预填：SwiftUI 会为同一个页面创建多个视图实例，`init`
    /// 可能作用在最终并未显示的那一个上，导致截图里是空的。放在 `onAppear`
    /// 只对真正上屏的实例生效。
    ///
    /// `demoSeedCount` 保证整个进程只填一次。这同时是「切页保留输入」的判据：
    /// 页面常驻时切回来 `onAppear` 不会再触发；若视图被销毁重建，新实例的
    /// `onAppear` 会触发但被计数挡住，于是显示空输入 —— 一眼就能区分。
    nonisolated(unsafe) private static var demoSeedCount = 0

    init() {
        // 便于截图验证其它档位：DEVTOYS_DIFF_MODE=characters|words|lines
        switch ProcessInfo.processInfo.environment["DEVTOYS_DIFF_MODE"] {
        case "characters": _mode = State(initialValue: .characters)
        case "lines": _mode = State(initialValue: .lines)
        default: break
        }
    }

    /// 首次上屏时注入示例文本（仅 `DEVTOYS_DIFF_DEMO=1`）。
    private func seedDemoTextIfNeeded() {
        guard ProcessInfo.processInfo.environment["DEVTOYS_DIFF_DEMO"] == "1" else { return }
        guard Self.demoSeedCount == 0 else { return }
        Self.demoSeedCount += 1
        guard original.isEmpty && modified.isEmpty else { return }
        original = """
        The quick brown fox jumps over the lazy dog.
        Pack my box with five dozen liquor jugs.
        How vexingly quick daft zebras jump!
        Sphinx of black quartz, judge my vow.
        """
        modified = """
        The quick red fox leaps over the lazy dog.
        Pack my box with six dozen liquor jugs.
        How vexingly quick daft zebras jump!
        Sphinx of black quartz, judge my vow.
        A wizard's job is to vex chumps quickly.
        """
    }

    // MARK: 模型

    private enum RowKind {
        case equal
        case removed
        case added
    }

    private enum Segment {
        case plain(String)
        case removed(String)
        case added(String)
    }

    private struct Row {
        var oldLine: Int?
        var newLine: Int?
        var kind: RowKind
        var segments: [Segment]
    }

    private enum TokenOp {
        case equal(String)
        case removed(String)
        case added(String)
    }

    // MARK: 配色（跟随深浅色）

    private var removedRowFill: Color {
        Color.red.opacity(colorScheme == .dark ? 0.16 : 0.075)
    }

    private var addedRowFill: Color {
        Color.green.opacity(colorScheme == .dark ? 0.16 : 0.075)
    }

    private var removedMarkFill: Color {
        Color.red.opacity(colorScheme == .dark ? 0.36 : 0.24)
    }

    private var addedMarkFill: Color {
        Color.green.opacity(colorScheme == .dark ? 0.36 : 0.24)
    }

    private var removedText: Color {
        colorScheme == .dark
            ? Color(red: 1.00, green: 0.62, blue: 0.66)
            : Color(red: 0.62, green: 0.05, blue: 0.15)
    }

    private var addedText: Color {
        colorScheme == .dark
            ? Color(red: 0.56, green: 0.94, blue: 0.64)
            : Color(red: 0.03, green: 0.42, blue: 0.17)
    }

    // MARK: 文本切分

    private func splitLines(_ text: String) -> [String] {
        text.isEmpty ? [] : text.components(separatedBy: "\n")
    }

    /// 比较用的键。开启「忽略空白」时把连续空白压成单个空格。
    private func lineKey(_ line: String) -> String {
        guard ignoreWhitespace else { return line }
        return line.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// 按「连续空白」/「连续非空白」切词，保留原始空白，便于原样拼回。
    private static func wordTokens(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var currentIsSpace = false

        for character in text {
            let isSpace = character.isWhitespace
            if current.isEmpty {
                current = String(character)
                currentIsSpace = isSpace
            } else if isSpace == currentIsSpace {
                current.append(character)
            } else {
                tokens.append(current)
                current = String(character)
                currentIsSpace = isSpace
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    // MARK: 行对齐

    private static func lineAlignment(_ a: [String], _ b: [String]) -> [(old: Int?, new: Int?)] {
        let n = a.count
        let m = b.count

        if n == 0 { return (0..<m).map { (old: nil, new: $0) } }
        if m == 0 { return (0..<n).map { (old: $0, new: nil) } }

        // 超大文本退回「全删 + 全增」，避免 O(n·m) 内存爆掉。
        guard n * m <= 4_000_000 else {
            return (0..<n).map { (old: $0, new: nil) } + (0..<m).map { (old: nil, new: $0) }
        }

        var table = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                table[i][j] = a[i] == b[j]
                    ? table[i + 1][j + 1] + 1
                    : max(table[i + 1][j], table[i][j + 1])
            }
        }

        var result: [(old: Int?, new: Int?)] = []
        var i = 0
        var j = 0

        while i < n && j < m {
            if a[i] == b[j] {
                result.append((i, j))
                i += 1
                j += 1
            } else if table[i + 1][j] >= table[i][j + 1] {
                result.append((i, nil))
                i += 1
            } else {
                result.append((nil, j))
                j += 1
            }
        }
        while i < n { result.append((i, nil)); i += 1 }
        while j < m { result.append((nil, j)); j += 1 }
        return result
    }

    // MARK: 行内 token 对比

    private static func tokenDiff(_ a: [String], _ b: [String]) -> [TokenOp] {
        let n = a.count
        let m = b.count

        if n == 0 { return b.map { .added($0) } }
        if m == 0 { return a.map { .removed($0) } }

        guard n * m <= 250_000 else {
            return a.map { .removed($0) } + b.map { .added($0) }
        }

        var table = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                table[i][j] = a[i] == b[j]
                    ? table[i + 1][j + 1] + 1
                    : max(table[i + 1][j], table[i][j + 1])
            }
        }

        var result: [TokenOp] = []
        var i = 0
        var j = 0

        while i < n && j < m {
            if a[i] == b[j] {
                result.append(.equal(a[i]))
                i += 1
                j += 1
            } else if table[i + 1][j] >= table[i][j + 1] {
                result.append(.removed(a[i]))
                i += 1
            } else {
                result.append(.added(b[j]))
                j += 1
            }
        }
        while i < n { result.append(.removed(a[i])); i += 1 }
        while j < m { result.append(.added(b[j])); j += 1 }
        return result
    }

    private static func mergeSegments(_ segments: [Segment]) -> [Segment] {
        var merged: [Segment] = []
        for segment in segments {
            switch segment {
            case let .plain(text):
                if let last = merged.last, case let .plain(previous) = last {
                    merged[merged.count - 1] = .plain(previous + text)
                } else {
                    merged.append(segment)
                }
            case let .removed(text):
                if let last = merged.last, case let .removed(previous) = last {
                    merged[merged.count - 1] = .removed(previous + text)
                } else {
                    merged.append(segment)
                }
            case let .added(text):
                if let last = merged.last, case let .added(previous) = last {
                    merged[merged.count - 1] = .added(previous + text)
                } else {
                    merged.append(segment)
                }
            }
        }
        return merged
    }

    private static func inlineSegments(_ a: String, _ b: String, mode: DiffMode) -> ([Segment], [Segment]) {
        let tokensA: [String]
        let tokensB: [String]

        if mode == .characters {
            tokensA = a.map(String.init)
            tokensB = b.map(String.init)
        } else {
            tokensA = wordTokens(a)
            tokensB = wordTokens(b)
        }

        var oldSegments: [Segment] = []
        var newSegments: [Segment] = []

        for op in tokenDiff(tokensA, tokensB) {
            switch op {
            case let .equal(text):
                oldSegments.append(.plain(text))
                newSegments.append(.plain(text))
            case let .removed(text):
                oldSegments.append(.removed(text))
            case let .added(text):
                newSegments.append(.added(text))
            }
        }

        return (mergeSegments(oldSegments), mergeSegments(newSegments))
    }

    // MARK: 组装行

    private func recompute() {
        let rawA = splitLines(original)
        let rawB = splitLines(modified)
        let alignment = Self.lineAlignment(rawA.map(lineKey), rawB.map(lineKey))

        var built: [Row] = []
        var index = 0

        while index < alignment.count {
            let step = alignment[index]

            // 两边都有的相同行。
            if let old = step.old, let new = step.new {
                built.append(Row(oldLine: old + 1, newLine: new + 1, kind: .equal,
                                 segments: [.plain(rawA[old])]))
                index += 1
                continue
            }

            // 收集一段连续的删除行，以及紧随其后的新增行。
            var removed: [Int] = []
            var added: [Int] = []

            // 只收集「纯删除」行（old 有值、new 为空）。相同行两侧都有值，
            // 若被吸进这里就会误判成新增/删除。
            while index < alignment.count,
                  let old = alignment[index].old,
                  alignment[index].new == nil {
                removed.append(old)
                index += 1
            }
            // 同理，只收集「纯新增」行（new 有值、old 为空）。
            while index < alignment.count,
                  let new = alignment[index].new,
                  alignment[index].old == nil {
                added.append(new)
                index += 1
            }

            // 删除行与新增行逐条配对，在行内做第二次对比。
            let pairs = min(removed.count, added.count)
            for pair in 0..<pairs {
                let oldLine = rawA[removed[pair]]
                let newLine = rawB[added[pair]]

                let oldSegments: [Segment]
                let newSegments: [Segment]

                if mode == .lines {
                    oldSegments = [.removed(oldLine)]
                    newSegments = [.added(newLine)]
                } else {
                    let result = Self.inlineSegments(oldLine, newLine, mode: mode)
                    oldSegments = result.0
                    newSegments = result.1
                }

                built.append(Row(oldLine: removed[pair] + 1, newLine: nil,
                                 kind: .removed, segments: oldSegments))
                built.append(Row(oldLine: nil, newLine: added[pair] + 1,
                                 kind: .added, segments: newSegments))
            }

            // 多出来的删除行。
            for remainder in pairs..<removed.count {
                built.append(Row(oldLine: removed[remainder] + 1, newLine: nil,
                                 kind: .removed, segments: [.removed(rawA[removed[remainder]])]))
            }
            // 多出来的新增行。
            for remainder in pairs..<added.count {
                built.append(Row(oldLine: nil, newLine: added[remainder] + 1,
                                 kind: .added, segments: [.added(rawB[added[remainder]])]))
            }
        }

        rows = built
        addedCount = built.filter { $0.kind == .added }.count
        removedCount = built.filter { $0.kind == .removed }.count

        if built.isEmpty {
            similarity = original.isEmpty && modified.isEmpty ? 0 : 100
        } else {
            let equal = built.filter { $0.kind == .equal }.count
            similarity = Int((Double(equal) / Double(built.count) * 100).rounded())
        }
    }

    // MARK: 文本输出

    private var unifiedText: String {
        rows.map { row in
            let prefix: String
            switch row.kind {
            case .equal: prefix = "  "
            case .removed: prefix = "- "
            case .added: prefix = "+ "
            }
            let body = row.segments.map { segment -> String in
                switch segment {
                case let .plain(text), let .removed(text), let .added(text):
                    return text
                }
            }.joined()
            return prefix + body
        }.joined(separator: "\n")
    }

    private func attributedText(for row: Row, strikethrough: Bool) -> AttributedString {
        var result = AttributedString()

        for segment in row.segments {
            var piece: AttributedString
            switch segment {
            case let .plain(text):
                piece = AttributedString(text)
            case let .removed(text):
                piece = AttributedString(text)
                piece.backgroundColor = removedMarkFill
                piece.foregroundColor = removedText
                // 只有词/字符级的部分删除才加删除线；整行删除时
                // 满屏删除线太重，改用红底 + 红字表达即可。
                if strikethrough {
                    piece.strikethroughStyle = .single
                }
            case let .added(text):
                piece = AttributedString(text)
                piece.backgroundColor = addedMarkFill
                piece.foregroundColor = addedText
            }
            result.append(piece)
        }

        if result.characters.isEmpty {
            result = AttributedString(" ")
        }
        return result
    }

    private func marker(for kind: RowKind) -> String {
        switch kind {
        case .equal: return ""
        case .removed: return "\u{2212}"
        case .added: return "+"
        }
    }

    private func rowBackground(_ kind: RowKind) -> Color {
        switch kind {
        case .equal: return .clear
        case .removed: return removedRowFill
        case .added: return addedRowFill
        }
    }

    private func numberColor(_ kind: RowKind, active: Bool) -> Color {
        guard active else { return Color.secondary.opacity(0.45) }
        return kind == .removed ? removedText : addedText
    }

    // MARK: 视图

    private func rowView(_ row: Row) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Text(row.oldLine.map(String.init) ?? "")
                .foregroundStyle(numberColor(row.kind, active: row.kind == .removed))
                .frame(width: 34, alignment: .trailing)

            Text(row.newLine.map(String.init) ?? "")
                .foregroundStyle(numberColor(row.kind, active: row.kind == .added))
                .frame(width: 34, alignment: .trailing)
                .padding(.trailing, 6)

            Text(marker(for: row.kind))
                .foregroundStyle(row.kind == .removed ? removedText : (row.kind == .added ? addedText : .clear))
                .frame(width: 12, alignment: .center)

            Text(attributedText(for: row, strikethrough: mode != .lines))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
        }
        .font(.system(size: 12, design: .monospaced))
        .frame(minHeight: 18)
        .background(rowBackground(row.kind))
        // 行号槽与正文之间一条极淡的分隔，帮助长行时定位。
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Theme.hairline)
                .frame(width: 1)
                .offset(x: 86)
        }
    }

    private var hasChanges: Bool {
        addedCount > 0 || removedCount > 0
    }

    private var diffPane: some View {
        Group {
            if original.isEmpty && modified.isEmpty {
                Text("在上方输入两段文本后显示差异")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if rows.isEmpty || !hasChanges {
                Text("两段文本完全相同")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                            rowView(row)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: 文件载入

    /// 统一换行并去掉 UTF-8 BOM，避免 Windows 文件（CRLF）在按行 diff 时
    /// 每行末尾多出一个 \r，导致「看起来一样」却全是差异。
    static func normalizeLoadedText(_ data: Data) -> String? {
        guard var text = String(data: data, encoding: .utf8) else { return nil }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        return text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    private struct FileLoadError: Error {
        let message: String
    }

    private static func loadTextFile(_ url: URL, completion: @escaping (Result<(String, String), FileLoadError>) -> Void) {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            guard let text = normalizeLoadedText(data) else {
                completion(.failure(FileLoadError(message: "「\(url.lastPathComponent)」不是有效的 UTF-8 文本文件")))
                return
            }
            completion(.success((text, url.lastPathComponent)))
        } catch {
            completion(.failure(FileLoadError(message: "读取「\(url.lastPathComponent)」失败：\(error.localizedDescription)")))
        }
    }

    private func loadFile(_ url: URL, into side: Side) {
        Self.loadTextFile(url) { result in
            DispatchQueue.main.async {
                switch result {
                case let .success((text, name)):
                    loadError = nil
                    if side == .original {
                        original = text
                        originalFileName = name
                    } else {
                        modified = text
                        modifiedFileName = name
                    }
                case let .failure(error):
                    loadError = error.message
                }
            }
        }
    }

    private func handleDrop(_ providers: [NSItemProvider], into side: Side, allowMultiple: Bool) -> Bool {
        guard !providers.isEmpty else { return false }
        if !allowMultiple, providers.count > 1 { return false }
        if allowMultiple, providers.count >= 2 {
            readDroppedFile(providers[0], into: .original)
            readDroppedFile(providers[1], into: .modified)
            return true
        }
        readDroppedFile(providers[0], into: side)
        return true
    }

    private func readDroppedFile(_ provider: NSItemProvider, into side: Side) {
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url else { return }
            loadFile(url, into: side)
        }
    }

    private func inputPane(_ side: Side) -> some View {
        let isOriginal = side == .original
        let text = Binding(
            get: { isOriginal ? original : modified },
            set: { newValue in
                if isOriginal { original = newValue } else { modified = newValue }
            }
        )
        let fileName = isOriginal ? originalFileName : modifiedFileName
        let targeted = isOriginal ? originalTargeted : modifiedTargeted

        return PaneBox(
            isOriginal ? "原始" : "修改后",
            headerAccessory: AnyView(
                HStack(spacing: 6) {
                    ActionButton(
                        symbol: "doc.open",
                        title: "打开文件",
                        help: "选择文本文件载入到「\(isOriginal ? "原始" : "修改后")」"
                    ) {
                        if isOriginal { showOriginalImporter = true } else { showModifiedImporter = true }
                    }
                    TextInputActions(text: text, labeled: true)
                }
            ),
            leadingAccessory: fileName.map { name in
                AnyView(
                    HStack(spacing: 4) {
                        Image(systemName: "doc.text")
                        Text(name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                )
            }
        ) {
            CodeEditor(
                text: text,
                placeholder: isOriginal ? "粘贴原始文本，或直接拖入文件…" : "粘贴修改后的文本，或直接拖入文件…"
            )
        }
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: 2)
                .opacity(targeted ? 1 : 0)
        )
        .onDrop(of: [.fileURL], isTargeted: isOriginal ? $originalTargeted : $modifiedTargeted) { providers in
            handleDrop(providers, into: side, allowMultiple: false)
        }
        .fileImporter(
            isPresented: isOriginal ? $showOriginalImporter : $showModifiedImporter,
            allowedContentTypes: [.data],
            allowsMultipleSelection: false
        ) { result in
            if case let .success(urls) = result, let url = urls.first {
                loadFile(url, into: side)
            }
        }
    }

    /// 截图/命令行验证用：通过 `DEVTOYS_DIFF_FILE_A` / `B` 走同一条文件载入链路。
    private func seedFilesIfNeeded() {
        let env = ProcessInfo.processInfo.environment
        if let path = env["DEVTOYS_DIFF_FILE_A"], !path.isEmpty {
            loadFile(URL(fileURLWithPath: path), into: .original)
        }
        if let path = env["DEVTOYS_DIFF_FILE_B"], !path.isEmpty {
            loadFile(URL(fileURLWithPath: path), into: .modified)
        }
    }

    var body: some View {
        ToolScaffold {
            VStack(spacing: Theme.gap) {
                if let loadError {
                    InlineError(message: loadError)
                }

                HStack(spacing: Theme.gap) {
                    inputPane(.original)
                    inputPane(.modified)
                }
                .frame(minHeight: 140)
                // 一次拖入两个文件时，分别落入左右两侧。
                .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                    handleDrop(providers, into: .original, allowMultiple: true)
                }

                PaneBox("差异", headerAccessory: AnyView(CopyButton(value: unifiedText, help: "复制统一 diff", title: "复制"))) {
                    diffPane
                        // 抵消 PaneBox 内容区的 10pt 左右内边距，让红/绿行底色
                        // 一直铺到卡片边缘，与参考图一致。
                        .padding(.horizontal, -10)
                }
                .frame(minHeight: 160)
            }
        } controls: {
            OptionBar {
                Picker("", selection: $mode) {
                    ForEach(DiffMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 186)

                Toggle("忽略空白", isOn: $ignoreWhitespace)
                    .toggleStyle(.checkbox)

                if hasChanges {
                    StatChip(label: "新增", value: "\(addedCount)", tint: .green)
                    StatChip(label: "删除", value: "\(removedCount)", tint: .red)
                    StatChip(label: "相似", value: "\(similarity)%")
                }

                ActionButton(symbol: "arrow.left.arrow.right", title: "交换两侧") {
                    swap(&original, &modified)
                }
            }
        }
        .onAppear {
            seedDemoTextIfNeeded()
            seedFilesIfNeeded()
            recompute()
        }
        .onChange(of: original) { _, _ in recompute() }
        .onChange(of: modified) { _, _ in recompute() }
        .onChange(of: mode) { _, _ in recompute() }
        .onChange(of: ignoreWhitespace) { _, _ in recompute() }
    }
}
