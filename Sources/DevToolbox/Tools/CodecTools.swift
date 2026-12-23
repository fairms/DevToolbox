import SwiftUI
import AppKit
import CryptoKit

// MARK: - Base64

struct Base64ToolView: View {
    private enum Source: String, CaseIterable {
        case text = "文本"
        case file = "文件"
    }

    private enum OutputFormat: String, CaseIterable {
        case text = "文本"
        case hex = "Hex"
    }

    private static let hexPreviewLimit = 4096

    @State private var input = ""
    @State private var decoding = false
    @State private var urlSafe = false
    @State private var wrap = false
    @State private var source: Source = .text
    @State private var outputFormat: OutputFormat = .text
    @State private var fileName: String?
    @State private var fileBytes: Data?
    @State private var loadError: String?

    private var decodedData: Data? {
        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return Self.decodeBase64(input, urlSafe: urlSafe)
    }

    private var decodedText: String? {
        guard let data = decodedData else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private var showingHex: Bool {
        decoding && outputFormat == .hex
    }

    private var errorMessage: String? {
        if decoding {
            if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
            guard let data = decodedData else { return "不是合法的 Base64" }
            if outputFormat == .text, decodedText == nil {
                return "解码结果不是有效的 UTF-8 文本（\(data.count) 字节），可切到 Hex 查看或保存文件"
            }
            return nil
        }

        if source == .file, fileBytes == nil {
            return loadError ?? "请选择一个文件"
        }
        return nil
    }

    private var output: String {
        if decoding {
            guard let data = decodedData else { return "" }
            if showingHex {
                return Self.hexDump(data, limit: Self.hexPreviewLimit)
            }
            return decodedText ?? ""
        }

        let data: Data
        if source == .file {
            guard let fileBytes else { return "" }
            data = fileBytes
        } else {
            data = Data(input.utf8)
        }

        var encoded = data.base64EncodedString()
        if urlSafe {
            encoded = encoded
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }
        if wrap {
            encoded = encoded.chunked(every: 76).joined(separator: "\n")
        }
        return encoded
    }

    /// 8 字节/行 hex dump：偏移 + 十六进制 + 可打印 ASCII。
    /// 半栏宽下 16 字节/行会把 ASCII 列挤到下一行，8 字节/行无需横向滚动。
    static func hexDump(_ data: Data, limit: Int = 4096) -> String {
        let bytesPerLine = 8
        let shown = data.prefix(limit)
        var lines: [String] = []
        var offset = 0
        shown.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            while offset < bytes.count {
                let end = min(offset + bytesPerLine, bytes.count)
                let hexPart = (offset..<end).map { String(format: "%02X", bytes[$0]) }
                    .joined(separator: " ")
                let padding = String(repeating: "   ", count: bytesPerLine - (end - offset))
                let ascii = (offset..<end).map { i -> String in
                    let b = bytes[i]
                    return (0x20...0x7E).contains(b) ? String(UnicodeScalar(b)) : "."
                }.joined()
                lines.append(String(format: "%08X  %@%@  |%@|", offset, hexPart, padding, ascii))
                offset = end
            }
        }
        if data.count > limit {
            lines.append("… 仅显示前 \(limit) 字节（共 \(data.count) 字节），保存文件可获取完整内容")
        }
        return lines.joined(separator: "\n")
    }

    private static func decodeBase64(_ raw: String, urlSafe: Bool) -> Data? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
        if urlSafe {
            text = text
                .replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/")
        }
        let padded = text.padding(toLength: ((text.count + 3) / 4) * 4, withPad: "=", startingAt: 0)
        // Do not ignore unknown characters: silently dropping them hides typos.
        return Data(base64Encoded: padded)
    }

    private var inputTitle: String {
        if decoding { return "Base64 输入" }
        return source == .file ? "文件" : "文本输入"
    }

    @ViewBuilder
    private var outputActions: some View {
        if decoding, decodedData != nil {
            ActionButton(symbol: "square.and.arrow.down", title: "保存文件", help: "保存解码文件") {
                saveDecoded()
            }
        }
        CopyButton(value: output, title: "复制")
    }

    var body: some View {
        ToolScaffold {
            VStack(alignment: .leading, spacing: Theme.gap) {
                if let errorMessage {
                    InlineError(message: errorMessage)
                }

                SplitPanes {
                    PaneBox(inputTitle, headerAccessory: AnyView(
                        Group {
                            if decoding || source == .text {
                                TextInputActions(text: $input, labeled: true)
                            } else {
                                ActionButton(symbol: "xmark", title: "移除文件", help: "移除文件") { clearFile() }
                            }
                        }
                    )) {
                        if decoding || source == .text {
                            CodeEditor(text: $input, placeholder: decoding ? "粘贴 Base64…" : "输入要编码的文本…")
                        } else {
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
                        }
                    }
                } output: {
                    PaneBox(showingHex ? "输出 · Hex" : "输出", headerAccessory: AnyView(outputActions)) {
                        CodeEditor(text: .constant(output), isEditable: false)
                    }
                }
            }
        } controls: {
            OptionBar {
                Picker("", selection: $decoding) {
                    Text("编码").tag(false)
                    Text("解码").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)

                Picker("", selection: $source) {
                    Text("文本").tag(Source.text)
                    Text(decoding ? "导出文件" : "文件").tag(Source.file)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 170)

                if decoding {
                    Picker("", selection: $outputFormat) {
                        ForEach(OutputFormat.allCases, id: \.self) { format in
                            Text(format.rawValue).tag(format)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 108)
                }

                Toggle("URL-safe", isOn: $urlSafe).toggleStyle(.checkbox)
                Toggle("76 字符折行", isOn: $wrap).toggleStyle(.checkbox)
                    .disabled(decoding)

                if decoding, let data = decodedData {
                    StatChip(label: "字节", value: "\(data.count)")
                }
                if !decoding, source == .file, let fileBytes {
                    StatChip(label: "文件", value: ByteCountFormatter.string(fromByteCount: Int64(fileBytes.count), countStyle: .file))
                }
            }
        }
        .onAppear(perform: seedIfNeeded)
        .onChange(of: input) { _, _ in syncOutputFormat() }
        .onChange(of: urlSafe) { _, _ in syncOutputFormat() }
        .onChange(of: decoding) { _, _ in syncOutputFormat() }
    }

    /// 解码出非 UTF-8 字节时自动切到 Hex，省得用户再点一次。
    private func syncOutputFormat() {
        if !decoding {
            outputFormat = .text
            return
        }
        guard let data = decodedData, String(data: data, encoding: .utf8) == nil else { return }
        outputFormat = .hex
    }

    private func seedIfNeeded() {
        let env = ProcessInfo.processInfo.environment
        if let seed = env["DEVTOYS_BASE64_INPUT"], !seed.isEmpty {
            input = seed
        }
        if env["DEVTOYS_BASE64_DECODE"] == "1" { decoding = true }
        if env["DEVTOYS_BASE64_FORMAT"] == "hex" { outputFormat = .hex }
        syncOutputFormat()
    }

    private func load(_ url: URL) {
        loadError = nil
        let didAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didAccess { url.stopAccessingSecurityScopedResource() }
        }
        do {
            fileBytes = try Data(contentsOf: url)
            fileName = url.lastPathComponent
        } catch {
            fileBytes = nil
            fileName = nil
            loadError = "读取失败：\(error.localizedDescription)"
        }
    }

    private func clearFile() {
        fileBytes = nil
        fileName = nil
        loadError = nil
    }

    private func saveDecoded() {
        guard let data = decodedData else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = decodedText == nil ? "decoded.bin" : "decoded.txt"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            try? data.write(to: url)
        }
    }
}

// MARK: - URL

struct URLToolView: View {
    private enum Scope: String, CaseIterable {
        case full = "完整 URL"
        case queryValue = "查询值"
    }

    @State private var input = ""
    @State private var decoding = false
    @State private var scope: Scope = .full

    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    /// RFC 3986 reserved characters must survive when encoding a whole URL.
    private static let urlAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~:/?#[]@!$&'()*+,;=%"
    )

    private var errorMessage: String? {
        guard decoding, !input.isEmpty, input.removingPercentEncoding == nil else { return nil }
        return "不是合法的百分号编码"
    }

    private var output: String {
        if decoding {
            return input.removingPercentEncoding ?? ""
        }
        let allowed = scope == .full ? Self.urlAllowed : Self.unreserved
        return input.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    private struct Breakdown {
        var rows: [(String, String)] = []
        var params: [(String, String)] = []
    }

    private var breakdown: Breakdown? {
        let candidate = decoding ? output : (scope == .full ? input : "")
        guard let components = URLComponents(string: candidate) else { return nil }
        guard components.scheme != nil || components.host != nil || components.query != nil else {
            return nil
        }

        var result = Breakdown()
        if let scheme = components.scheme { result.rows.append(("协议", scheme)) }
        if let host = components.host { result.rows.append(("主机", host)) }
        if let port = components.port { result.rows.append(("端口", "\(port)")) }
        if !components.path.isEmpty { result.rows.append(("路径", components.path)) }
        if let fragment = components.fragment { result.rows.append(("片段", fragment)) }

        result.params = components.queryItems?.map { ($0.name, $0.value ?? "") } ?? []
        return result
    }

    private var paramTSV: String {
        (breakdown?.params ?? []).map { "\($0.0)\t\($0.1)" }.joined(separator: "\n")
    }

    var body: some View {
        ToolScaffold {
            VStack(alignment: .leading, spacing: Theme.gap) {
                if let errorMessage {
                    InlineError(message: errorMessage)
                }

                HStack(spacing: Theme.gap) {
                    VStack(spacing: 12) {
                        PaneBox("输入", headerAccessory: AnyView(TextInputActions(text: $input, labeled: true))) {
                            CodeEditor(text: $input, placeholder: "输入文本或 URL…")
                        }
                        .frame(minHeight: 110)

                        PaneBox("输出", headerAccessory: AnyView(CopyButton(value: output, title: "复制"))) {
                            CodeEditor(text: .constant(output), isEditable: false)
                        }
                        .frame(minHeight: 110)
                    }
                    .frame(minWidth: 320)

                    VStack(spacing: 12) {
                        PaneBox("结构") {
                            ResultTable(
                                headers: ["部分", "值"],
                                rows: breakdown?.rows.map { [$0.0, $0.1] } ?? [],
                                embedded: true,
                                emptyMessage: "输入一个完整 URL 以查看结构"
                            )
                        }
                        .frame(minHeight: 130)

                        PaneBox("查询参数", headerAccessory: AnyView(CopyButton(value: paramTSV, help: "复制参数", title: "复制"))) {
                            ResultTable(
                                headers: ["键", "值"],
                                rows: breakdown?.params.map { [$0.0, $0.1] } ?? [],
                                embedded: true,
                                emptyMessage: "没有查询参数"
                            )
                        }
                        .frame(minHeight: 130)
                    }
                    .frame(minWidth: 280)
                }
            }
        } controls: {
            OptionBar {
                Picker("", selection: $decoding) {
                    Text("编码").tag(false)
                    Text("解码").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)

                Picker("", selection: $scope) {
                    ForEach(Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 190)
                .disabled(decoding)

                if let breakdown, !breakdown.params.isEmpty {
                    StatChip(label: "查询参数", value: "\(breakdown.params.count)")
                }
            }
        }
    }
}

// MARK: - JWT

struct JWTToolView: View {
    @State private var input = ""
    @State private var secret = ""

    private struct Claim {
        let key: String
        let value: String
        let note: String
    }

    private struct Decoded {
        var header: String = ""
        var payload: String = ""
        var signature: String = ""
        var alg: String = ""
        var claims: [Claim] = []
        var error: String?
        var expiry: String = ""
        var expirySeconds: Double?
        var signatureStatus: (text: String, ok: Bool)?
    }

    private var decoded: Decoded { decode() }

    private func decode() -> Decoded {
        let parts = input
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: ".")

        guard parts.count >= 2 else {
            return Decoded(error: input.isEmpty ? nil : "JWT 至少需要两段，用 . 分隔")
        }

        var result = Decoded()
        result.header = Self.prettyJSON(parts[0])
        result.payload = Self.prettyJSON(parts[1])
        result.signature = parts.count > 2 ? parts[2] : ""

        guard let headerObject = try? JSONValue.parse(Self.rawJSON(parts[0])) else {
            result.error = "无法解析 header"
            return result
        }

        if case let .object(members) = headerObject,
           let alg = members.first(where: { $0.key == "alg" }),
           case let .string(value) = alg.value {
            result.alg = value
        }

        guard let payloadObject = try? JSONValue.parse(Self.rawJSON(parts[1])) else {
            result.error = "无法解析 payload"
            return result
        }

        if case let .object(members) = payloadObject {
            for member in members {
                let rendered = Self.render(member.value)
                var note = ""
                if ["exp", "iat", "nbf", "auth_time", "updated_at"].contains(member.key),
                   case let .number(literal) = member.value,
                   let raw = Double(literal) {
                    let seconds = raw > 1e11 ? raw / 1000 : raw
                    note = Self.dateFormatter.string(from: Date(timeIntervalSince1970: seconds))
                    if member.key == "exp" { result.expirySeconds = seconds }
                }
                result.claims.append(Claim(key: member.key, value: rendered, note: note))
            }

            if parts.count > 2 {
                result.claims.append(Claim(key: "signature", value: result.signature, note: "Base64URL"))
            }

            if let expSeconds = result.expirySeconds {
                let note = Self.dateFormatter.string(from: Date(timeIntervalSince1970: expSeconds))
                let expired = expSeconds < Date().timeIntervalSince1970
                result.expiry = expired ? "已过期（\(note)）" : "有效至 \(note)"
            }
        }

        if !secret.isEmpty, parts.count >= 3 {
            if result.alg.hasPrefix("HS") {
                result.signatureStatus = verifyHS(
                    signingInput: parts[0] + "." + parts[1],
                    signature: parts[2],
                    secret: secret,
                    alg: result.alg
                )
            } else {
                result.signatureStatus = ("不支持 \(result.alg.isEmpty ? "未知的" : result.alg) 算法签名校验", false)
            }
        }

        return result
    }

    private func verifyHS(
        signingInput: String,
        signature: String,
        secret: String,
        alg: String
    ) -> (text: String, ok: Bool) {
        let key = SymmetricKey(data: Data(secret.utf8))
        let expected: Data

        switch alg {
        case "HS256": expected = Data(HMAC<SHA256>.authenticationCode(for: Data(signingInput.utf8), using: key))
        case "HS384": expected = Data(HMAC<SHA384>.authenticationCode(for: Data(signingInput.utf8), using: key))
        case "HS512": expected = Data(HMAC<SHA512>.authenticationCode(for: Data(signingInput.utf8), using: key))
        default: return ("不支持的算法 \(alg)", false)
        }

        let actual = Self.base64URLDecode(signature) ?? Data()
        let ok = actual == expected
        return (ok ? "签名校验通过" : "签名校验失败", ok)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    private static func base64URLDecode(_ segment: String) -> Data? {
        var text = segment
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        text = text.padding(toLength: ((text.count + 3) / 4) * 4, withPad: "=", startingAt: 0)
        return Data(base64Encoded: text)
    }

    private static func rawJSON(_ segment: String) -> String {
        guard let data = base64URLDecode(segment),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    private static func prettyJSON(_ segment: String) -> String {
        let raw = rawJSON(segment)
        guard let value = try? JSONValue.parse(raw) else { return "✗ 无法解码这一段" }
        var options = JSONValue.FormatOptions()
        options.indentWidth = 2
        return value.serialized(options: options)
    }

    private static func render(_ value: JSONValue) -> String {
        switch value {
        case let .string(text): return text
        case let .number(literal): return literal
        case let .bool(flag): return flag ? "true" : "false"
        case .null: return "null"
        default:
            var options = JSONValue.FormatOptions()
            options.minify = true
            return value.serialized(options: options)
        }
    }

    private var claimTSV: String {
        decoded.claims
            .map { "\($0.key)\t\($0.value)\t\($0.note)" }
            .joined(separator: "\n")
    }

    var body: some View {
        ToolScaffold {
            VStack(alignment: .leading, spacing: Theme.gap) {
                if let error = decoded.error {
                    InlineError(message: error)
                }

                PaneBox("Token", headerAccessory: AnyView(TextInputActions(text: $input, labeled: true))) {
                    CodeEditor(text: $input, placeholder: "粘贴 JWT…")
                }
                .frame(minHeight: 90)

                HStack(spacing: 10) {
                    SecureField("校验密钥（可选，仅 HMAC）", text: $secret)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                }

                HStack(spacing: Theme.gap) {
                    PaneBox("Header", headerAccessory: AnyView(CopyButton(value: decoded.header, help: "复制 Header", title: "复制"))) {
                        CodeEditor(text: .constant(decoded.header), isEditable: false)
                    }
                    .frame(minWidth: 220)

                    PaneBox("Payload", headerAccessory: AnyView(CopyButton(value: decoded.payload, help: "复制 Payload", title: "复制"))) {
                        CodeEditor(text: .constant(decoded.payload), isEditable: false)
                    }
                    .frame(minWidth: 220)
                }
                .frame(minHeight: 130)

                PaneBox("声明", headerAccessory: AnyView(CopyButton(value: claimTSV, help: "复制为 TSV", title: "复制"))) {
                    ResultTable(
                        headers: ["键", "值", "说明"],
                        rows: decoded.claims.map { [$0.key, $0.value, $0.note] },
                        embedded: true,
                        emptyMessage: "粘贴 JWT 后显示声明"
                    )
                }
                .frame(minHeight: 120)
            }
        } controls: {
            // 空态不渲染控制条：否则会留下一条没有任何内容的灰色卡片。
            if !input.isEmpty {
                OptionBar {
                    if !decoded.alg.isEmpty {
                        StatChip(label: "算法", value: decoded.alg)
                    }
                    if !decoded.expiry.isEmpty {
                        StatChip(
                            label: "有效期",
                            value: decoded.expiry,
                            tint: decoded.expiry.hasPrefix("已过期") ? .orange : .green
                        )
                    }
                    if let status = decoded.signatureStatus {
                        StatChip(
                            label: "签名",
                            value: status.text,
                            tint: status.ok ? .green : .red
                        )
                    }
                }
            }
        }
    }
}

// MARK: - Escape / Unescape

struct EscapeToolView: View {
    @State private var input = ""
    @State private var unescaping = false
    @State private var escapeUnicode = false

    private var output: String {
        unescaping ? Self.unescape(input) : Self.escape(input, unicode: escapeUnicode)
    }

    static func escape(_ text: String, unicode: Bool) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x08: result += "\\b"
            case 0x09: result += "\\t"
            case 0x0A: result += "\\n"
            case 0x0B: result += "\\v"
            case 0x0C: result += "\\f"
            case 0x0D: result += "\\r"
            case 0x00: result += "\\0"
            case 0x22: result += "\\\""
            case 0x27: result += "\\'"
            case 0x5C: result += "\\\\"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F || (unicode && scalar.value > 0x7E) {
                    result += escapedUnicodeScalar(scalar)
                } else {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result
    }

    /// Emoji and other supplementary characters need a UTF-16 surrogate pair.
    private static func escapedUnicodeScalar(_ scalar: Unicode.Scalar) -> String {
        let value = scalar.value
        if value <= 0xFFFF {
            return String(format: "\\u%04x", value)
        }
        let adjusted = value - 0x10000
        let high = 0xD800 + (adjusted >> 10)
        let low = 0xDC00 + (adjusted & 0x3FF)
        return String(format: "\\u%04x\\u%04x", high, low)
    }

    static func unescape(_ text: String) -> String {
        let characters = Array(text)
        var result = ""
        var index = 0

        func readHex4(from cursor: inout Int) -> UInt32? {
            guard cursor + 4 <= characters.count else { return nil }
            var hex = ""
            for _ in 0..<4 {
                hex.append(characters[cursor])
                cursor += 1
            }
            return UInt32(hex, radix: 16)
        }

        while index < characters.count {
            let character = characters[index]
            index += 1

            guard character == "\\" else {
                result.append(character)
                continue
            }
            guard index < characters.count else {
                result.append("\\")
                break
            }

            let escaped = characters[index]
            index += 1

            switch escaped {
            case "b": result.append(Unicode.Scalar(0x08)!.description)
            case "t": result.append("\t")
            case "n": result.append("\n")
            case "v": result.append(Unicode.Scalar(0x0B)!.description)
            case "f": result.append(Unicode.Scalar(0x0C)!.description)
            case "r": result.append("\r")
            case "0": result.append("\0")
            case "\"": result.append("\"")
            case "'": result.append("'")
            case "\\": result.append("\\")
            case "u":
                guard let high = readHex4(from: &index) else {
                    result += "\\u"
                    continue
                }

                if (0xD800...0xDBFF).contains(high),
                   index + 1 < characters.count,
                   characters[index] == "\\",
                   characters[index + 1] == "u" {
                    let saved = index
                    index += 2
                    if let low = readHex4(from: &index),
                       (0xDC00...0xDFFF).contains(low) {
                        let combined = 0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00)
                        if let scalar = Unicode.Scalar(combined) {
                            result.unicodeScalars.append(scalar)
                            continue
                        }
                    }
                    index = saved
                }

                if let scalar = Unicode.Scalar(high) {
                    result.unicodeScalars.append(scalar)
                } else {
                    result += String(format: "\\u%04x", high)
                }
            default:
                result.append(escaped)
            }
        }
        return result
    }

    var body: some View {
        ToolScaffold {
            SplitPanes {
                PaneBox("输入", headerAccessory: AnyView(TextInputActions(text: $input, labeled: true))) {
                    CodeEditor(text: $input, placeholder: "输入文本…")
                }
            } output: {
                PaneBox("输出", headerAccessory: AnyView(CopyButton(value: output, title: "复制"))) {
                    CodeEditor(text: .constant(output), isEditable: false)
                }
            }
        } controls: {
            OptionBar {
                Picker("", selection: $unescaping) {
                    Text("转义").tag(false)
                    Text("反转义").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 160)

                Toggle("非 ASCII 转 \\uXXXX", isOn: $escapeUnicode)
                    .toggleStyle(.checkbox)
                    .disabled(unescaping)
            }
        }
    }
}

// MARK: - Helpers

extension String {
    func chunked(every size: Int) -> [String] {
        guard size > 0 else { return [self] }
        var chunks: [String] = []
        var index = startIndex
        while index < endIndex {
            let next = self.index(index, offsetBy: size, limitedBy: endIndex) ?? endIndex
            chunks.append(String(self[index..<next]))
            index = next
        }
        return chunks
    }
}
