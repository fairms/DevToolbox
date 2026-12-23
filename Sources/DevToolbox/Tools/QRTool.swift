import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 二维码编解码：文本生成二维码图片，或从图片识别二维码内容。
struct QRToolView: View {
    private enum Mode: String, CaseIterable {
        case generate = "生成"
        case decode = "识别"
    }

    @State private var mode: Mode = .generate
    @State private var input = ""
    @State private var level: QRCode.CorrectionLevel = .medium
    @State private var qrImage: CGImage?

    @State private var sourceImage: NSImage?
    @State private var decodeFileName: String?
    @State private var decodedItems: [String] = []

    @State private var errorMessage: String?
    @State private var saveNote: String?

    private var decodedText: String { decodedItems.joined(separator: "\n") }
    private var byteCount: Int { input.utf8.count }

    // MARK: - Body

    var body: some View {
        ToolScaffold {
            VStack(alignment: .leading, spacing: Theme.gap) {
                if let errorMessage {
                    InlineError(message: errorMessage)
                } else if let saveNote {
                    InlineNote(message: saveNote)
                }

                if mode == .generate {
                    generateView
                } else {
                    decodeView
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

                Divider().frame(height: 26)

                if mode == .generate {
                    Text("纠错")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Picker("", selection: $level) {
                        ForEach(QRCode.CorrectionLevel.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 124)

                    StatChip(label: "内容", value: "\(byteCount) 字节")
                    if let qrImage {
                        StatChip(label: "尺寸", value: "\(qrImage.width)×\(qrImage.height)")
                    }
                } else {
                    ActionButton(
                        symbol: "photo.on.rectangle",
                        title: "选择图片",
                        style: .prominent,
                        help: "选择含二维码的图片（PNG / JPEG）"
                    ) {
                        pickImage()
                    }
                    ActionButton(symbol: "doc.on.clipboard", title: "粘贴图片", help: "从剪贴板读取图片") {
                        pasteImage()
                    }
                    if let decodeFileName {
                        Text(decodeFileName)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
        }
        .onAppear(perform: seedIfNeeded)
        .onChange(of: input) { _, _ in
            if mode == .generate { regenerate() }
        }
        .onChange(of: level) { _, _ in
            if mode == .generate { regenerate() }
        }
        .onChange(of: mode) { _, newMode in
            errorMessage = nil
            saveNote = nil
            if newMode == .generate { regenerate() }
        }
    }

    // MARK: - 生成

    private var generateView: some View {
        SplitPanes {
            PaneBox("内容", headerAccessory: AnyView(TextInputActions(text: $input, labeled: true))) {
                CodeEditor(text: $input, placeholder: "输入网址、文本或任意内容…")
            }
        } output: {
            PaneBox("二维码", headerAccessory: AnyView(
                HStack(spacing: 6) {
                    ActionButton(symbol: "square.and.arrow.down", title: "保存 PNG", help: "保存二维码图片") {
                        savePNG()
                    }
                    ActionButton(symbol: "doc.on.doc", title: "复制图片", help: "把二维码图片复制到剪贴板") {
                        copyImage()
                    }
                }
                .disabled(qrImage == nil)
            )) {
                if let qrImage {
                    VStack(spacing: 10) {
                        Spacer(minLength: 0)
                        Image(nsImage: Self.nsImage(from: qrImage))
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 420, maxHeight: 420)
                            .padding(10)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        Text("\(qrImage.width)×\(qrImage.height) 像素 · 纠错 \(level.title)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Text("输入内容后自动生成二维码")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    // MARK: - 识别

    private var decodeView: some View {
        SplitPanes {
            PaneBox("图片", headerAccessory: AnyView(
                Group {
                    if sourceImage != nil {
                        ActionButton(symbol: "xmark", title: "移除", help: "移除当前图片") {
                            clearImage()
                        }
                    }
                }
            )) {
                if let sourceImage {
                    VStack(spacing: 8) {
                        Spacer(minLength: 0)
                        Image(nsImage: sourceImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 420, maxHeight: 420)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        if let decodeFileName {
                            Text(decodeFileName)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    FileDropZone(
                        prompt: "把二维码图片拖进来，或点击选择",
                        allowedTypes: [.image]
                    ) { url in
                        loadImage(url)
                    }
                    .padding(10)
                }
            }
        } output: {
            PaneBox("识别结果", headerAccessory: AnyView(
                CopyButton(value: decodedText, help: "复制识别结果", title: "复制")
            )) {
                if decodedItems.isEmpty {
                    Text("识别到的二维码内容会显示在这里")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        if decodedItems.count > 1 {
                            Text("识别到 \(decodedItems.count) 个二维码")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        CodeEditor(text: .constant(decodedText), isEditable: false)
                    }
                }
            }
        }
    }

    // MARK: - 逻辑

    private func regenerate() {
        saveNote = nil
        guard !input.isEmpty else {
            qrImage = nil
            errorMessage = nil
            return
        }
        let bytes = input.utf8.count
        if bytes > level.byteCapacity {
            qrImage = nil
            errorMessage = "内容过长：\(bytes) 字节，纠错级别 \(level.rawValue) 最多 \(level.byteCapacity) 字节"
            return
        }
        if let image = QRCode.makeImage(text: input, level: level) {
            qrImage = image
            errorMessage = nil
        } else {
            qrImage = nil
            errorMessage = "生成二维码失败（内容可能超出容量）"
        }
    }

    private func clearImage() {
        sourceImage = nil
        decodeFileName = nil
        decodedItems = []
        errorMessage = nil
    }

    private func pickImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            loadImage(url)
        }
    }

    private func loadImage(_ url: URL) {
        errorMessage = nil
        saveNote = nil
        let didAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didAccess { url.stopAccessingSecurityScopedResource() }
        }
        guard let image = NSImage(contentsOf: url) else {
            errorMessage = "无法读取图片：\(url.lastPathComponent)"
            return
        }
        acceptImage(image, name: url.lastPathComponent)
    }

    private func pasteImage() {
        errorMessage = nil
        saveNote = nil
        guard let image = NSPasteboard.general
            .readObjects(forClasses: [NSImage.self], options: nil)?
            .first as? NSImage else {
            errorMessage = "剪贴板里没有图片"
            return
        }
        acceptImage(image, name: "剪贴板图片")
    }

    private func acceptImage(_ image: NSImage, name: String) {
        guard let cg = Self.cgImage(from: image) else {
            errorMessage = "无法读取图片像素，请换一张 PNG / JPEG"
            return
        }
        sourceImage = image
        decodeFileName = name
        let results = QRCode.decode(image: cg)
        if results.isEmpty {
            decodedItems = []
            errorMessage = "图片里没有识别到二维码"
        } else {
            decodedItems = results
            errorMessage = nil
        }
    }

    private func savePNG() {
        guard let qrImage else { return }
        let rep = NSBitmapImageRep(cgImage: qrImage)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            errorMessage = "编码 PNG 失败"
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "qrcode.png"
        panel.allowedContentTypes = [.png]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url)
                Task { @MainActor in
                    saveNote = "已保存 \(url.lastPathComponent)（\(data.count) 字节）"
                }
            } catch {
                Task { @MainActor in
                    errorMessage = "保存失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private func copyImage() {
        guard let qrImage else { return }
        let image = Self.nsImage(from: qrImage)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
        saveNote = "二维码图片已复制到剪贴板"
    }

    private static func nsImage(from cg: CGImage) -> NSImage {
        NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    private static func cgImage(from image: NSImage) -> CGImage? {
        image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    // MARK: - 截图种子

    private func seedIfNeeded() {
        let env = ProcessInfo.processInfo.environment
        let demo = env["DEVTOYS_QR_TEXT"]
            ?? (env["DEVTOYS_QR_DEMO"] == "1"
                ? "https://devtoys.example.com/tools/qrcode?id=42"
                : nil)
        guard let demo else { return }

        if env["DEVTOYS_QR_MODE"] == "decode" {
            mode = .decode
            if let cg = QRCode.makeImage(text: demo, level: level) {
                acceptImage(Self.nsImage(from: cg), name: "demo-qr.png")
            }
        } else {
            input = demo
            regenerate()
        }
    }
}
