import SwiftUI

/// AES 加解密：三栏布局（明文 / 参数与操作 / 密文），贴近常见在线 AES 工具。
/// 算法全部在 `Core/AES.swift`，使用系统 CommonCrypto，零外部依赖。
struct AESToolView: View {
    @State private var input = ""
    @State private var output = ""

    @State private var contentEncoding: AESContentEncoding = .utf8
    @State private var mode: AESMode = .ecb
    @State private var padding: AESPadding = .pkcs7
    @State private var keySize: AESKeySize = .bits128
    @State private var ciphertextFormat: AESOutputFormat = .auto

    @State private var key = ""
    @State private var keyIsHex = false
    @State private var deriveKey = false
    @State private var iv = ""
    @State private var ivIsHex = false

    @State private var errorMessage: String?
    @State private var statusNote: String?

    private var resolvedCipherFormat: AESOutputFormat {
        ciphertextFormat == .auto ? .base64 : ciphertextFormat
    }

    var body: some View {
        ToolScaffold {
            VStack(alignment: .leading, spacing: Theme.gap) {
                if let errorMessage {
                    InlineError(message: errorMessage)
                } else if let statusNote {
                    InlineNote(message: statusNote)
                }

                HStack(alignment: .top, spacing: Theme.gap) {
                    PaneBox("输入", headerAccessory: AnyView(
                        TextInputActions(text: $input, labeled: true)
                    )) {
                        CodeEditor(text: $input, placeholder: "请输入需要加密或解密的内容…")
                    }

                    controlColumn
                        .frame(width: 196)

                    PaneBox("输出", headerAccessory: AnyView(
                        CopyButton(value: output, help: "复制结果", title: "复制")
                    )) {
                        CodeEditor(text: .constant(output), isEditable: false)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } controls: {
            OptionBar {
                StatChip(label: "模式", value: mode.rawValue)
                StatChip(label: "填充", value: padding.rawValue)
                StatChip(label: "密钥", value: keySize.label)
                if !output.isEmpty {
                    StatChip(label: "输出", value: "\(output.count) 字符")
                }
                ActionButton(symbol: "key", title: "随机密钥", help: "生成随机十六进制密钥并填入") {
                    key = AES.randomKeyHex(size: keySize)
                    keyIsHex = true
                    deriveKey = false
                    errorMessage = nil
                }
                if mode.usesIV {
                    ActionButton(symbol: "number", title: "随机 IV", help: "生成随机 16 字节 IV 并填入") {
                        iv = AES.randomIVHex()
                        ivIsHex = true
                        errorMessage = nil
                    }
                }
            }
        }
        .onAppear(perform: seedIfNeeded)
        .onChange(of: keySize) { _, _ in
            // 密钥长度变化时，原先自动生成的定长 Hex 密钥不再匹配，清空避免误用。
            if keyIsHex && !deriveKey {
                key = ""
            }
        }
    }

    // MARK: - 中间控件列

    private var controlColumn: some View {
        VStack(alignment: .leading, spacing: 9) {
            labeledPicker("明文编码", selection: $contentEncoding, width: 186)
            labeledPicker("模式", selection: $mode, width: 186)
            labeledPicker("填充", selection: $padding, width: 186)
            labeledPicker("密钥长度", selection: $keySize, width: 186)

            VStack(alignment: .leading, spacing: 4) {
                Text(deriveKey ? "密码" : "KEY / 密钥")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                TextField(deriveKey ? "输入任意密码（SHA-256 派生）" : "KEY（\(keySize.byteCount) 字节）", text: $key)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
                    .frame(height: 26)
                HStack(spacing: 8) {
                    Toggle("从密码派生", isOn: $deriveKey)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 10.5))
                    Toggle("Hex", isOn: $keyIsHex)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 10.5))
                        .disabled(deriveKey)
                }
            }

            if mode.usesIV {
                VStack(alignment: .leading, spacing: 4) {
                    Text("IV（16 字节，留空 = 全 0）")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    TextField("IV", text: $iv)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))
                        .frame(height: 26)
                    Toggle("Hex", isOn: $ivIsHex)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 10.5))
                }
            }

            HStack(spacing: 8) {
                ActionButton(symbol: "lock", title: "加密", style: .tinted(Color(red: 0.25, green: 0.66, blue: 0.37))) {
                    perform(.encrypt)
                }
                .frame(maxWidth: .infinity)
                ActionButton(symbol: "lock.open", title: "解密", style: .tinted(Color(red: 0.90, green: 0.58, blue: 0.20))) {
                    perform(.decrypt)
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.top, 2)

            labeledPicker("密文格式", selection: $ciphertextFormat, width: 186)
        }
        .font(.system(size: 12))
    }

    /// 原生 `.pickerStyle(.menu)` 会把选中文字在框内居中，所以标签同样居中，
    /// 保证标签与下拉中轴对齐、框左边缘与 KEY 输入框一致。宽度 186 足够不截断。
    private func labeledPicker<T: RawRepresentable & CaseIterable & Hashable>(
        _ label: String,
        selection: Binding<T>,
        width: CGFloat
    ) -> some View where T.RawValue == String {
        VStack(alignment: .center, spacing: 4) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
            Picker("", selection: selection) {
                ForEach(Array(T.allCases), id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: width, height: 26)
        }
    }

    // MARK: - 执行

    private enum Operation {
        case encrypt, decrypt
    }

    private func perform(_ operation: Operation) {
        errorMessage = nil
        statusNote = nil
        do {
            let rawKey = try AES.resolveKey(
                key,
                size: keySize,
                isHex: keyIsHex,
                deriveFromPassword: deriveKey
            )
            let rawIV = mode.usesIV ? try AES.resolveIV(iv, isHex: ivIsHex) : Data()

            switch operation {
            case .encrypt:
                guard !input.isEmpty else {
                    errorMessage = "请输入要加密的内容"
                    return
                }
                let plaintext = try AES.parseContent(input, encoding: contentEncoding)
                let cipher = try AES.encrypt(
                    plaintext,
                    key: rawKey,
                    iv: rawIV,
                    mode: mode,
                    padding: padding
                )
                output = AES.formatCiphertext(cipher, format: resolvedCipherFormat)
                statusNote = "加密完成：\(plaintext.count) 字节 → \(cipher.count) 字节（\(mode.rawValue) / \(padding.rawValue)）"

            case .decrypt:
                let candidates = try AES.parseCiphertextCandidates(input, format: ciphertextFormat)
                var plain: Data?
                var lastError: Error?
                for candidate in candidates {
                    do {
                        plain = try AES.decrypt(
                            candidate,
                            key: rawKey,
                            iv: rawIV,
                            mode: mode,
                            padding: padding
                        )
                        break
                    } catch {
                        lastError = error
                    }
                }
                guard let plain else {
                    throw lastError ?? AESError.noValidDecryption
                }
                output = AES.formatContent(plain, encoding: contentEncoding)
                statusNote = "解密完成：\(plain.count) 字节"
            }
        } catch let error as AESError {
            output = ""
            errorMessage = error.description
        } catch {
            output = ""
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - 截图种子

    private func seedIfNeeded() {
        let env = ProcessInfo.processInfo.environment
        // 与内容无关的开关先解析，单独传模式/格式种子时也能生效。
        // 大小写不敏感匹配，避免 "hex" 与 rawValue "Hex" 不一致而静默失效。
        func match<T: CaseIterable>(_ raw: String?, in options: T.Type, title: (T) -> String) -> T? {
            guard let raw else { return nil }
            return options.allCases.first { title($0).caseInsensitiveCompare(raw) == .orderedSame }
        }
        if let picked = match(env["DEVTOYS_AES_MODE"], in: AESMode.self, title: \.rawValue) { mode = picked }
        if let picked = match(env["DEVTOYS_AES_PADDING"], in: AESPadding.self, title: \.rawValue) { padding = picked }
        if let picked = match(env["DEVTOYS_AES_KEYSIZE"], in: AESKeySize.self, title: { $0.rawValue.replacingOccurrences(of: "bits", with: "") }) { keySize = picked }
        if let picked = match(env["DEVTOYS_AES_FORMAT"], in: AESOutputFormat.self, title: \.rawValue) { ciphertextFormat = picked }
        if let picked = match(env["DEVTOYS_AES_ENCODING"], in: AESContentEncoding.self, title: \.rawValue) { contentEncoding = picked }
        if let raw = env["DEVTOYS_AES_KEY"] { key = raw }
        if let raw = env["DEVTOYS_AES_IV"] { iv = raw }
        if env["DEVTOYS_AES_KEY_HEX"] == "1" { keyIsHex = true }
        if env["DEVTOYS_AES_IV_HEX"] == "1" { ivIsHex = true }
        if env["DEVTOYS_AES_DERIVE"] == "1" { deriveKey = true }

        guard env["DEVTOYS_AES_DEMO"] == "1" || env["DEVTOYS_AES_DECRYPT"] == "1" else { return }

        let demoPlaintext = "DevToolbox · AES 加解密演示\n支持 ECB / CBC / CTR / CFB / OFB，PKCS7 / NoPadding / ZeroPadding，128 / 192 / 256 bits。"
        if key.isEmpty { key = "0123456789abcdef" }
        if env["DEVTOYS_AES_DECRYPT"] == "1",
           let rawKey = try? AES.resolveKey(key, size: keySize, isHex: keyIsHex, deriveFromPassword: deriveKey),
           let rawIV = try? AES.resolveIV(iv, isHex: ivIsHex),
           let cipher = try? AES.encrypt(
               Data(demoPlaintext.utf8),
               key: rawKey,
               iv: rawIV,
               mode: mode,
               padding: padding
           ) {
            input = AES.formatCiphertext(cipher, format: ciphertextFormat == .hex ? .hex : .base64)
            output = ""
            perform(.decrypt)
        } else {
            input = demoPlaintext
            output = ""
            perform(.encrypt)
        }
    }
}
