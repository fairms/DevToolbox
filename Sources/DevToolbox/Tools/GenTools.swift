import SwiftUI
import CryptoKit
import CommonCrypto

// MARK: - Hash

struct HashToolView: View {
    private enum Source: String, CaseIterable {
        case text = "文本"
        case file = "文件"
    }

    @State private var input = ""
    @State private var uppercase = false
    @State private var source: Source = .text
    @State private var fileName: String?
    @State private var fileData: Data?
    @State private var loadError: String?

    @State private var hmacSecret = ""

    init(input: String = "", hmacSecret: String = "") {
        _input = State(initialValue: input)
        _hmacSecret = State(initialValue: hmacSecret)
    }

    private var payload: Data? {
        switch source {
        case .text:
            // Empty input must not silently produce the digest of an empty string.
            return input.isEmpty ? nil : Data(input.utf8)
        case .file:
            return fileData
        }
    }

    private var digests: [(String, String)] {
        guard let data = payload else { return [] }
        let raw: [(String, String)] = [
            ("MD5", Self.md5(data)),
            ("SHA-1", Self.sha1(data)),
            ("SHA-256", Self.sha256(data)),
            ("SHA-384", Self.sha384(data)),
            ("SHA-512", Self.sha512(data))
        ]
        return raw.map { ($0.0, uppercase ? $0.1.uppercased() : $0.1) }
    }

    private var hmacDigests: [(String, String)] {
        guard !hmacSecret.isEmpty, let data = payload else { return [] }
        let key = SymmetricKey(data: Data(hmacSecret.utf8))

        let raw: [(String, String)] = [
            ("HMAC-SHA-256", Self.hex(Array(HMAC<SHA256>.authenticationCode(for: data, using: key)))),
            ("HMAC-SHA-384", Self.hex(Array(HMAC<SHA384>.authenticationCode(for: data, using: key)))),
            ("HMAC-SHA-512", Self.hex(Array(HMAC<SHA512>.authenticationCode(for: data, using: key))))
        ]
        return raw.map { ($0.0, uppercase ? $0.1.uppercased() : $0.1) }
    }

    private var digestRows: [[String]] {
        digests.map { [$0.0, $0.1] }
    }

    private var hmacRows: [[String]] {
        hmacDigests.map { [$0.0, $0.1] }
    }

    private var errorMessage: String? {
        if source == .file, fileData == nil {
            return loadError ?? "请选择一个文件"
        }
        return nil
    }

    private static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func md5(_ data: Data) -> String {
        var digest = [UInt8](repeating: 0, count: Int(CC_MD5_DIGEST_LENGTH))
        data.withUnsafeBytes { buffer in
            _ = CC_MD5(buffer.baseAddress, CC_LONG(data.count), &digest)
        }
        return hex(digest)
    }

    static func sha1(_ data: Data) -> String {
        hex(Array(Insecure.SHA1.hash(data: data)))
    }

    static func sha256(_ data: Data) -> String {
        hex(Array(SHA256.hash(data: data)))
    }

    static func sha384(_ data: Data) -> String {
        hex(Array(SHA384.hash(data: data)))
    }

    static func sha512(_ data: Data) -> String {
        hex(Array(SHA512.hash(data: data)))
    }

    var body: some View {
        ToolScaffold {
            VStack(alignment: .leading, spacing: Theme.gap) {
                if let errorMessage {
                    InlineError(message: errorMessage)
                }

                SplitPanes {
                    PaneBox(source == .file ? "文件" : "输入", headerAccessory: AnyView(
                        Group {
                            if source == .file {
                                ActionButton(symbol: "xmark", title: "移除文件", help: "移除文件") {
                                    fileData = nil
                                    fileName = nil
                                    loadError = nil
                                }
                            } else {
                                TextInputActions(text: $input, labeled: true)
                            }
                        }
                    )) {
                        if source == .file {
                            VStack(spacing: 8) {
                                FileDropZone(prompt: "把文件拖进来，或点击选择", allowedTypes: [.data]) { url in
                                    load(url)
                                }
                                if let fileName {
                                    Text(fileName)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(10)
                        } else {
                            CodeEditor(text: $input, placeholder: "输入要计算摘要的文本…")
                        }
                    }
                } output: {
                    // The output column fills its pane: digests take the slack,
                    // HMAC sizes to its own content. Letting both shrink to fit
                    // left a tall empty band under two short cards.
                    VStack(spacing: Theme.gap) {
                        PaneBox("摘要") {
                            ScrollView {
                                ResultTable(
                                    headers: ["算法", "摘要"],
                                    rows: digestRows,
                                    embedded: true,
                                    emptyMessage: "输入文本或选择文件后显示摘要",
                                    rowCopy: true,
                                    rowCopyHelp: "复制摘要",
                                    showHeaders: false,
                                    fullText: true
                                )
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                            }
                        }
                        .frame(maxHeight: .infinity)

                        PaneBox("HMAC") {
                            VStack(spacing: 8) {
                                HStack(spacing: 8) {
                                    SecureField("密钥", text: $hmacSecret)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(size: 12, design: .monospaced))
                                        .frame(maxWidth: 260)
                                    Spacer(minLength: 0)
                                }

                                ResultTable(
                                    headers: ["算法", "HMAC"],
                                    rows: hmacRows,
                                    embedded: true,
                                    emptyMessage: hmacSecret.isEmpty
                                        ? "输入密钥后同时显示三种 HMAC"
                                        : "输入文本或选择文件后显示 HMAC",
                                    rowCopy: true,
                                    rowCopyHelp: "复制 HMAC",
                                    showHeaders: false,
                                    fullText: true
                                )
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        } controls: {
            OptionBar {
                Picker("", selection: $source) {
                    ForEach(Source.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)

                Toggle("大写", isOn: $uppercase).toggleStyle(.checkbox)

                if let data = payload {
                    StatChip(
                        label: "输入",
                        value: ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
                    )
                }
            }
        }
    }

    private func load(_ url: URL) {
        loadError = nil
        let didAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didAccess { url.stopAccessingSecurityScopedResource() }
        }
        do {
            fileData = try Data(contentsOf: url)
            fileName = url.lastPathComponent
        } catch {
            fileData = nil
            fileName = nil
            loadError = "读取失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - UUID

struct UUIDToolView: View {
    enum Version: String, CaseIterable {
        case v4 = "4 (GUID)"
        case v7 = "7 (时间序)"
    }

    /// Hard ceiling. The list is one `NSTextView`, but 100k rows is already a
    /// ~3.7 MB document, so going higher buys little and costs a visible stall
    /// on the first layout pass.
    static let countRange = 1...100_000

    /// `DEVTOYS_UUID_COUNT` lets the verification harness open the page with a
    /// large list without driving the stepper through hundreds of clicks.
    static var launchCount: Int? {
        guard let raw = ProcessInfo.processInfo.environment["DEVTOYS_UUID_COUNT"],
              let value = Int(raw) else { return nil }
        return value
    }

    @State private var version: Version = .v4
    @State private var count: Int
    @State private var uppercase = false
    @State private var hyphens = true

    /// The entire list lives in one string so a single text view renders it:
    /// ten thousand rows cost one view, and drag-selection / Cmd-A / Cmd-C are
    /// native behaviour instead of one hover hit-test per row.
    @State private var text = ""
    @State private var revision = 0
    @State private var selection = ""
    @State private var totalLines = 0
    @State private var isGenerating = false

    @State private var debounceTask: Task<Void, Never>?
    @State private var genTask: Task<Void, Never>?

    init(count: Int? = nil) {
        let initial = count ?? Self.launchCount ?? 100
        _count = State(
            initialValue: min(max(initial, Self.countRange.lowerBound), Self.countRange.upperBound)
        )
    }

    private var selectedLineCount: Int {
        selection.split(separator: "\n", omittingEmptySubsequences: true).count
    }

    var body: some View {
        ToolScaffold {
            VStack(spacing: Theme.gap) {
                configBar
                resultPane
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onAppear {
            if text.isEmpty { generate() }
        }
        .onChange(of: version) { _, _ in generate() }
        .onChange(of: uppercase) { _, _ in generate() }
        .onChange(of: hyphens) { _, _ in generate() }
        .onChange(of: count) { _, newValue in
            let clamped = min(max(newValue, Self.countRange.lowerBound), Self.countRange.upperBound)
            if clamped != newValue {
                count = clamped
                return
            }
            scheduleGenerate()
        }
        .onDisappear {
            debounceTask?.cancel()
            genTask?.cancel()
        }
    }

    // MARK: Controls

    private var configBar: some View {
        OptionBar {
            labeled("版本") {
                Picker("", selection: $version) {
                    ForEach(Version.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 128)
            }

            Divider().frame(height: 26)

            labeled("数量") {
                HStack(spacing: 5) {
                    TextField("", value: $count, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .frame(width: 76)
                    Stepper("", value: $count, in: Self.countRange)
                        .labelsHidden()
                }
            }

            Divider().frame(height: 26)

            Toggle("连字符", isOn: $hyphens).toggleStyle(.checkbox)
            Toggle("大写", isOn: $uppercase).toggleStyle(.checkbox)

            if isGenerating {
                ProgressView().controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private func labeled<Control: View>(
        _ title: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            control()
        }
    }

    // MARK: Results

    private var resultPane: some View {
        PaneBox(
            "UUID(s)",
            headerAccessory: AnyView(actionBar),
            leadingAccessory: AnyView(statusBar)
        ) {
            SelectableTextView(text: text, revision: revision, selection: $selection)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Left side of the footer: how much is there and how much is selected.
    private var statusBar: some View {
        HStack(spacing: 8) {
            Text("共 \(totalLines) 行")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .monospacedDigit()

            if selectedLineCount > 0 {
                Text("已选 \(selectedLineCount) 行")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }

    /// Right side of the footer: the actual actions.
    private var actionBar: some View {
        HStack(spacing: 6) {
            if selectedLineCount > 0 {
                CopyButton(value: selection, help: "复制选中的行", title: "复制选中")
            }
            ActionButton(symbol: "arrow.clockwise", title: "重新生成") { generate() }
            CopyButton(value: text, help: "复制全部 UUID", title: "复制全部")
        }
    }

    // MARK: Generation

    /// Typing in the count field should not rebuild 10k rows on every keystroke.
    private func scheduleGenerate() {
        debounceTask?.cancel()
        debounceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            generate()
        }
    }

    private func generate() {
        genTask?.cancel()

        let requested = min(max(count, Self.countRange.lowerBound), Self.countRange.upperBound)
        if count != requested { count = requested }

        let version = self.version
        let uppercase = self.uppercase
        let hyphens = self.hyphens

        isGenerating = true
        selection = ""

        genTask = Task { @MainActor in
            // Building 100k UUIDs off the main actor keeps the window responsive;
            // only the finished string is handed back.
            let built = await Task.detached(priority: .userInitiated) {
                Self.makeList(count: requested, version: version, uppercase: uppercase, hyphens: hyphens)
            }.value

            guard !Task.isCancelled else { return }

            text = built
            totalLines = requested
            revision &+= 1
            isGenerating = false
        }
    }

    nonisolated private static func makeList(
        count: Int,
        version: Version,
        uppercase: Bool,
        hyphens: Bool
    ) -> String {
        var lines: [String] = []
        lines.reserveCapacity(count)

        for _ in 0..<count {
            var value = version == .v4 ? UUID().uuidString.lowercased() : uuidV7()
            if !hyphens {
                value.removeAll { $0 == "-" }
            }
            lines.append(uppercase ? value.uppercased() : value)
        }

        return lines.joined(separator: "\n")
    }

    /// RFC 9562 version 7: 48-bit millisecond timestamp followed by randomness,
    /// so the values sort chronologically as strings.
    ///
    /// `nonisolated` because `makeList` builds the batch on a detached task;
    /// inheriting the view's `@MainActor` hop here would reintroduce the stall
    /// the detached build exists to avoid.
    nonisolated static func uuidV7() -> String {
        let milliseconds = UInt64(Date().timeIntervalSince1970 * 1000)
        var bytes = [UInt8](repeating: 0, count: 16)

        for index in 0..<6 {
            bytes[5 - index] = UInt8((milliseconds >> (8 * UInt64(index))) & 0xFF)
        }
        for index in 6..<16 {
            bytes[index] = UInt8.random(in: 0...255)
        }

        bytes[6] = (bytes[6] & 0x0F) | 0x70 // version 7
        bytes[8] = (bytes[8] & 0x3F) | 0x80 // RFC variant

        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        let groups = [
            hex.prefix(8),
            hex.dropFirst(8).prefix(4),
            hex.dropFirst(12).prefix(4),
            hex.dropFirst(16).prefix(4),
            hex.dropFirst(20).prefix(12)
        ]
        return groups.joined(separator: "-")
    }
}
