import SwiftUI
import AppKit

/// GZIP 压缩 / 解压。文本与文件都支持；解压时校验 CRC32 与长度。
struct GzipToolView: View {
    private enum Mode: String, CaseIterable {
        case compress = "压缩"
        case decompress = "解压"
    }

    private enum Source: String, CaseIterable {
        case text = "文本"
        case file = "文件"
    }

    private struct Computed {
        let data: Data
        let text: String?
        let header: GzipHeader?
        let inputSize: Int
        let empty: Bool
    }

    @State private var mode: Mode = .compress
    @State private var source: Source = .text
    @State private var input = ""

    @State private var fileName: String?
    @State private var fileData: Data?
    @State private var loadError: String?

    @State private var outputData: Data?
    @State private var outputText: String?
    @State private var header: GzipHeader?
    @State private var inputSize = 0
    @State private var errorMessage: String?
    @State private var note: String?

    @State private var workTask: Task<Void, Never>?

    // MARK: - Body

    var body: some View {
        ToolScaffold {
            VStack(alignment: .leading, spacing: Theme.gap) {
                if let loadError {
                    InlineError(message: loadError)
                } else if let errorMessage {
                    InlineError(message: errorMessage)
                } else if let note {
                    InlineNote(message: note)
                }

                SplitPanes {
                    PaneBox(inputTitle, headerAccessory: AnyView(inputActions)) {
                        inputContent
                    }
                } output: {
                    PaneBox(outputTitle, headerAccessory: AnyView(outputActions)) {
                        outputContent
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } controls: {
            OptionBar {
                Picker("", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 140)

                Picker("", selection: $source) {
                    ForEach(Source.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 130)

                Divider().frame(height: 26)

                if let outputData, outputData.count > 0 {
                    if mode == .compress, inputSize > 0 {
                        StatChip(label: "原始", value: Self.byteText(inputSize))
                        StatChip(label: "压缩后", value: Self.byteText(outputData.count))
                        StatChip(label: "节省", value: savingsText(input: inputSize, output: outputData.count))
                    } else if mode == .decompress {
                        StatChip(label: "GZIP", value: Self.byteText(inputSize))
                        StatChip(label: "解压后", value: Self.byteText(outputData.count))
                        if let name = header?.fileName, !name.isEmpty {
                            StatChip(label: "原文件名", value: name)
                        }
                    }
                }
            }
        }
        .onAppear(perform: seedIfNeeded)
        .onChange(of: mode) { _, _ in scheduleRecompute() }
        .onChange(of: source) { _, _ in
            note = nil
            scheduleRecompute()
        }
        .onChange(of: input) { _, _ in
            if source == .text { scheduleRecompute() }
        }
        .onChange(of: fileData) { _, _ in
            if source == .file { scheduleRecompute() }
        }
        .onDisappear {
            workTask?.cancel()
        }
    }

    // MARK: - 输入区

    private var inputTitle: String {
        switch mode {
        case .compress:
            return source == .text ? "文本" : "待压缩文件"
        case .decompress:
            return source == .text ? "GZIP Base64" : "GZIP 文件"
        }
    }

    @ViewBuilder
    private var inputActions: some View {
        if source == .text {
            TextInputActions(text: $input, labeled: true)
        } else if fileData != nil {
            ActionButton(symbol: "xmark", title: "移除文件", help: "移除当前文件") {
                fileData = nil
                fileName = nil
                loadError = nil
            }
        } else {
            ActionButton(symbol: "folder", title: "选择文件", help: "选择本地文件") {
                pickFile()
            }
        }
    }

    @ViewBuilder
    private var inputContent: some View {
        if source == .text {
            CodeEditor(
                text: $input,
                placeholder: mode == .compress
                    ? "输入要压缩的文本…"
                    : "粘贴 GZIP 的 Base64（或切到「文件」拖入 .gz）…"
            )
        } else if fileData == nil {
            FileDropZone(
                prompt: mode == .compress ? "把要压缩的文件拖进来，或点击选择" : "把 .gz 文件拖进来，或点击选择",
                allowedTypes: [.data]
            ) { url in
                loadFile(url)
            }
            .padding(10)
        } else {
            VStack(spacing: 8) {
                Spacer(minLength: 0)
                Image(systemName: "doc.zipper")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(.secondary)
                Text(fileName ?? "未命名文件")
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(Self.byteText(fileData?.count ?? 0))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - 输出区

    private var outputTitle: String {
        mode == .compress ? "压缩结果" : "解压结果"
    }

    @ViewBuilder
    private var outputActions: some View {
        if mode == .compress {
            if outputData != nil {
                ActionButton(symbol: "doc.on.clipboard", title: "复制 Base64", help: "复制 GZIP 数据的 Base64，便于粘贴到解压页") {
                    copyBase64()
                }
                ActionButton(symbol: "square.and.arrow.down", title: "保存 .gz", style: .prominent, help: "保存为 .gz 文件") {
                    saveOutput()
                }
            }
        } else {
            if let outputText {
                CopyButton(value: outputText, help: "复制解压后的文本", title: "复制文本")
            }
            if outputData != nil {
                ActionButton(symbol: "square.and.arrow.down", title: "保存文件", style: .prominent, help: "保存解压后的文件") {
                    saveOutput()
                }
            }
        }
    }

    @ViewBuilder
    private var outputContent: some View {
        if let outputData, outputData.count > 0 {
            VStack(alignment: .leading, spacing: 6) {
                if mode == .decompress, let header {
                    Text(headerSummary(header))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .padding(.top, 6)
                }
                if mode == .decompress, let outputText {
                    CodeEditor(text: .constant(outputText), isEditable: false)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        if mode == .decompress {
                            Text("内容不是有效的 UTF-8 文本（\(outputData.count) 字节），以下为十六进制预览，可保存为文件。")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .padding(.top, 6)
                        }
                        CodeEditor(text: .constant(Self.hexPreview(outputData)), isEditable: false)
                    }
                }
            }
        } else {
            Text(mode == .compress ? "压缩后的 GZIP 数据会显示在这里" : "解压后的内容会显示在这里")
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func headerSummary(_ header: GzipHeader) -> String {
        var parts: [String] = ["GZIP 头 \(header.headerSize) 字节"]
        if let name = header.fileName, !name.isEmpty { parts.append("文件名 \(name)") }
        if let comment = header.comment, !comment.isEmpty { parts.append("注释 \(comment)") }
        if let mtime = header.mtime {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH:mm"
            parts.append("修改时间 \(formatter.string(from: mtime))")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - 计算

    private func scheduleRecompute(immediate: Bool = false) {
        workTask?.cancel()
        let mode = self.mode
        let source = self.source
        let input = self.input
        let fileData = self.fileData
        let fileName = self.fileName

        workTask = Task { @MainActor in
            if !immediate {
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
            guard !Task.isCancelled else { return }

            let result = await Task.detached(priority: .userInitiated) { () -> Result<Computed, Error> in
                do {
                    return .success(try Self.compute(
                        mode: mode,
                        source: source,
                        input: input,
                        fileData: fileData,
                        fileName: fileName
                    ))
                } catch {
                    return .failure(error)
                }
            }.value
            guard !Task.isCancelled else { return }
            apply(result)
        }
    }

    private func apply(_ result: Result<Computed, Error>) {
        switch result {
        case .success(let computed):
            if computed.empty {
                outputData = nil
                outputText = nil
                header = nil
                inputSize = 0
                errorMessage = nil
            } else {
                outputData = computed.data
                outputText = computed.text
                header = computed.header
                inputSize = computed.inputSize
                errorMessage = nil
            }
        case .failure(let error):
            outputData = nil
            outputText = nil
            header = nil
            inputSize = 0
            errorMessage = "\(error)"
        }
    }

    nonisolated private static func compute(
        mode: Mode,
        source: Source,
        input: String,
        fileData: Data?,
        fileName: String?
    ) throws -> Computed {
        switch mode {
        case .compress:
            let payload: Data
            if source == .text {
                guard !input.isEmpty else {
                    return Computed(data: Data(), text: nil, header: nil, inputSize: 0, empty: true)
                }
                payload = Data(input.utf8)
            } else {
                guard let fileData else {
                    return Computed(data: Data(), text: nil, header: nil, inputSize: 0, empty: true)
                }
                payload = fileData
            }
            let name = source == .file ? fileName : nil
            let compressed = Gzip.compress(payload, fileName: name)
            return Computed(data: compressed, text: nil, header: nil, inputSize: payload.count, empty: false)

        case .decompress:
            let raw: Data
            if source == .text {
                let compact = input.components(separatedBy: .whitespacesAndNewlines).joined()
                guard !compact.isEmpty else {
                    return Computed(data: Data(), text: nil, header: nil, inputSize: 0, empty: true)
                }
                let padded = compact.padding(
                    toLength: ((compact.count + 3) / 4) * 4,
                    withPad: "=",
                    startingAt: 0
                )
                guard let decoded = Data(base64Encoded: padded) else {
                    throw GzipError.corrupted("输入不是合法的 Base64（可切到「文件」选择 .gz）")
                }
                raw = decoded
            } else {
                guard let fileData else {
                    return Computed(data: Data(), text: nil, header: nil, inputSize: 0, empty: true)
                }
                raw = fileData
            }
            let header = try Gzip.firstHeader(raw)
            let out = try Gzip.decompress(raw)
            let text = String(data: out, encoding: .utf8)
            return Computed(data: out, text: text, header: header, inputSize: raw.count, empty: false)
        }
    }

    // MARK: - 动作

    private func pickFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.data]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            loadFile(url)
        }
    }

    private func loadFile(_ url: URL) {
        loadError = nil
        note = nil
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

    private func copyBase64() {
        guard let outputData else { return }
        copyToPasteboard(outputData.base64EncodedString())
        note = "已复制 GZIP 的 Base64（\(outputData.count) 字节）"
    }

    private func saveOutput() {
        guard let outputData else { return }
        let panel = NSSavePanel()
        if mode == .compress {
            let base: String
            if source == .file, let fileName, !fileName.isEmpty {
                base = fileName
            } else {
                base = "text"
            }
            panel.nameFieldStringValue = "\(base).gz"
        } else if let original = header?.fileName, !original.isEmpty {
            panel.nameFieldStringValue = original
        } else if source == .file, let fileName, fileName.hasSuffix(".gz") {
            panel.nameFieldStringValue = String(fileName.dropLast(3))
        } else {
            panel.nameFieldStringValue = "decompressed.bin"
        }
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try outputData.write(to: url)
                Task { @MainActor in
                    note = "已保存 \(url.lastPathComponent)（\(outputData.count) 字节）"
                }
            } catch {
                Task { @MainActor in
                    errorMessage = "保存失败：\(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: - 辅助

    private func savingsText(input: Int, output: Int) -> String {
        guard input > 0 else { return "—" }
        let ratio = Double(output) / Double(input)
        if ratio <= 1 {
            return "\(Int(((1 - ratio) * 100).rounded()))%"
        }
        return "增大 \(Int(((ratio - 1) * 100).rounded()))%"
    }

    private static func byteText(_ count: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
    }

    /// 十六进制 + ASCII 预览，只显示前 `limit` 字节。
    /// 每行 8 字节：13pt 等宽字体在半个窗口宽里不会折行。
    static func hexPreview(_ data: Data, limit: Int = 128) -> String {
        let bytes = [UInt8](data.prefix(limit))
        var lines: [String] = []
        var offset = 0
        while offset < bytes.count {
            let chunk = Array(bytes[offset..<min(offset + 8, bytes.count)])
            let hex = chunk.map { String(format: "%02X", $0) }.joined(separator: " ")
            let padded = hex.padding(toLength: 23, withPad: " ", startingAt: 0)
            let ascii = String(chunk.map { (0x20...0x7E).contains($0) ? Character(UnicodeScalar($0)) : "." })
            lines.append(String(format: "%08X  ", offset) + padded + "  " + ascii)
            offset += 8
        }
        if data.count > limit {
            lines.append("… 共 \(data.count) 字节，仅显示前 \(limit) 字节")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - 截图种子

    private func seedIfNeeded() {
        let env = ProcessInfo.processInfo.environment
        let demoText = "DevToolbox · GZIP 压缩演示\n"
            + "把一段文本压缩成 .gz，或把 .gz / Base64 解压回原文。\n"
            + "压缩结果会附带 CRC32 与原始长度校验，坏文件会明确报错。\n"
            + String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 12)

        if env["DEVTOYS_GZIP_MODE"] == "decompress" {
            let gz = Gzip.compress(Data(demoText.utf8))
            input = gz.base64EncodedString()
            mode = .decompress
            source = .text
            scheduleRecompute(immediate: true)
        } else if env["DEVTOYS_GZIP_DEMO"] == "1" {
            input = demoText
            mode = .compress
            source = .text
            scheduleRecompute(immediate: true)
        }
    }
}
