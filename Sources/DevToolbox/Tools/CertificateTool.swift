import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// X.509 证书解码：粘贴 PEM 或选择 .pem / .cer / .crt / .der 文件。
struct CertificateToolView: View {
    @State private var input = ""
    @State private var certs: [X509Certificate] = []
    @State private var selectedIndex = 0
    @State private var errorMessage: String?
    @State private var fileName: String?

    private var activeCert: X509Certificate? {
        certs.indices.contains(selectedIndex) ? certs[selectedIndex] : nil
    }

    // MARK: - Body

    var body: some View {
        ToolScaffold {
            VStack(alignment: .leading, spacing: Theme.gap) {
                if let errorMessage {
                    InlineError(message: errorMessage)
                }
                SplitPanes {
                    PaneBox("证书 PEM / DER", headerAccessory: AnyView(TextInputActions(text: $input, labeled: true))) {
                        CodeEditor(
                            text: $input,
                            placeholder: "粘贴 PEM（-----BEGIN CERTIFICATE-----）或 DER 的 Base64…"
                        )
                    }
                } output: {
                    PaneBox("证书详情", headerAccessory: AnyView(detailActions)) {
                        detailContent
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } controls: {
            OptionBar {
                ActionButton(
                    symbol: "checkmark.seal",
                    title: "选择证书",
                    style: .prominent,
                    help: "选择 .pem / .cer / .crt / .der 文件"
                ) {
                    pickFile()
                }

                if let fileName {
                    Text(fileName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Divider().frame(height: 26)

                StatChip(label: "证书", value: "\(certs.count)")

                if let cert = activeCert {
                    StatChip(label: "公钥", value: publicKeyChip(cert))
                    StatChip(label: "状态", value: cert.validityText(), tint: statusTint(cert))
                }
            }
        }
        .onAppear(perform: seedIfNeeded)
        .onChange(of: input) { _, _ in
            parse()
        }
    }

    // MARK: - 详情

    private var detailActions: some View {
        HStack(spacing: 6) {
            if certs.count > 1 {
                Picker("", selection: $selectedIndex) {
                    ForEach(certs.indices, id: \.self) { index in
                        Text("证书 \(index + 1)/\(certs.count)").tag(index)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 150)
            }
            if let cert = activeCert {
                CopyButton(
                    value: X509Certificate.pem(from: cert.der),
                    help: "复制证书 PEM",
                    title: "复制 PEM"
                )
                CopyButton(
                    value: cert.sha256Fingerprint(),
                    help: "复制 SHA-256 指纹",
                    title: "复制指纹"
                )
            }
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        if let cert = activeCert {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(cert.commonName ?? "（无 CN）")
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(cert.validityText())
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(statusTint(cert))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            statusTint(cert).opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                        )
                    Spacer(minLength: 0)
                }
                .padding(.top, 6)

                ScrollView {
                    ResultTable(
                        headers: ["字段", "值"],
                        rows: detailRows(for: cert),
                        embedded: true,
                        emptyMessage: "没有解析出字段",
                        rowCopy: true,
                        rowCopyHelp: "复制此值",
                        showHeaders: false,
                        fullText: true
                    )
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        } else {
            Text("粘贴 PEM 或选择证书文件后显示详细信息")
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func detailRows(for cert: X509Certificate) -> [[String]] {
        var rows: [[String]] = [
            ["状态", cert.validityText()],
            ["版本", "v\(cert.version)"],
            ["序列号（十六进制）", cert.serialHex],
            ["序列号（十进制）", cert.serialDecimal],
            ["签名算法", "\(cert.signatureAlgorithmName)（\(cert.signatureAlgorithmOID)）"],
            ["颁发者", cert.issuerString],
            ["主体", cert.subjectString],
            ["生效时间（UTC）", X509Certificate.utcDateText(cert.notBefore)],
            ["到期时间（UTC）", X509Certificate.utcDateText(cert.notAfter)],
            ["生效时间（本地）", X509Certificate.localDateText(cert.notBefore)],
            ["到期时间（本地）", X509Certificate.localDateText(cert.notAfter)],
            ["公钥", cert.publicKeyDetail],
            ["公钥算法 OID", cert.publicKeyAlgorithmOID],
            ["SHA-256 指纹", cert.sha256Fingerprint()],
            ["SHA-1 指纹", cert.sha1Fingerprint()],
            ["MD5 指纹", cert.md5Fingerprint()],
            ["SHA-256（Base64）", cert.sha256Base64()],
            ["签名长度", "\(cert.signatureByteCount) 字节"]
        ]
        if cert.extensions.isEmpty {
            rows.append(["扩展", "（无）"])
        } else {
            for ext in cert.extensions {
                let name = ext.critical ? "扩展 · \(ext.name)（关键）" : "扩展 · \(ext.name)"
                rows.append([name, ext.value])
            }
        }
        return rows
    }

    private func publicKeyChip(_ cert: X509Certificate) -> String {
        if let bits = cert.publicKeyBits {
            return "\(cert.publicKeyAlgorithmName) \(bits)"
        }
        return cert.publicKeyAlgorithmName
    }

    private func statusTint(_ cert: X509Certificate) -> Color {
        let now = Date()
        if now < cert.notBefore { return .orange }
        if now > cert.notAfter { return .red }
        return .green
    }

    // MARK: - 逻辑

    private func parse() {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            certs = []
            selectedIndex = 0
            errorMessage = nil
            return
        }
        do {
            let parsed = try X509Certificate.parseAll(input)
            certs = parsed
            if selectedIndex >= parsed.count { selectedIndex = 0 }
            errorMessage = nil
        } catch {
            certs = []
            selectedIndex = 0
            errorMessage = "\(error)"
        }
    }

    private func pickFile() {
        let panel = NSOpenPanel()
        var types: [UTType] = []
        for ext in ["pem", "cer", "crt", "der"] {
            if let type = UTType(filenameExtension: ext) { types.append(type) }
        }
        panel.allowedContentTypes = types.isEmpty ? [.data] : types
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            loadFile(url)
        }
    }

    private func loadFile(_ url: URL) {
        errorMessage = nil
        let didAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didAccess { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let data = try Data(contentsOf: url)
            if let text = String(data: data, encoding: .utf8), text.contains("-----BEGIN ") {
                input = text
            } else {
                // DER 或裸 Base64：解析后转成 PEM 放进输入框，界面状态统一。
                let parsed = try X509Certificate.parseAll(data: data)
                input = parsed.map { X509Certificate.pem(from: $0.der) }.joined(separator: "\n")
            }
            fileName = url.lastPathComponent
            parse()
        } catch {
            errorMessage = "\(error)"
        }
    }

    // MARK: - 截图种子

    private func seedIfNeeded() {
        let env = ProcessInfo.processInfo.environment
        guard env["DEVTOYS_CERT_DEMO"] == "1", input.isEmpty else { return }
        input = Self.demoPEM
        fileName = "devtoys.example.com.pem"
        parse()
    }

    private static let demoPEM = """
    -----BEGIN CERTIFICATE-----
    MIIEizCCA3OgAwIBAgIUEnQ9NJAFZCiyuwm2gNbvQ2H1zngwDQYJKoZIhvcNAQEL
    BQAwgZcxCzAJBgNVBAYTAkNOMREwDwYDVQQIDAhTaGFuZ2hhaTERMA8GA1UEBwwI
    U2hhbmdoYWkxFDASBgNVBAoMC0RldlRveXMgTGFiMQ4wDAYDVQQLDAVUb29sczEc
    MBoGA1UEAwwTZGV2dG95cy5leGFtcGxlLmNvbTEeMBwGCSqGSIb3DQEJARYPZGV2
    QGV4YW1wbGUuY29tMB4XDTI2MTIxODE0NTYyNVoXDTM2MTIxNTE0NTYyNVowgZcx
    CzAJBgNVBAYTAkNOMREwDwYDVQQIDAhTaGFuZ2hhaTERMA8GA1UEBwwIU2hhbmdo
    YWkxFDASBgNVBAoMC0RldlRveXMgTGFiMQ4wDAYDVQQLDAVUb29sczEcMBoGA1UE
    AwwTZGV2dG95cy5leGFtcGxlLmNvbTEeMBwGCSqGSIb3DQEJARYPZGV2QGV4YW1w
    bGUuY29tMIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAnsjVCeler6sm
    e8nDe4bt3tGYKgaNkilBhBu8NhLCTPXL72BsYaYDRs0j5UQJSyFBsbkq+N2vcAru
    pN3+u38K74xy/PGMWEEVODojvMumlauipRc2HDZUO8zuEY6F7fXfn5XEv0SSA4wu
    83BOiud8SbLjHsIvy33MBa2LCHr3fMtM6NAmQe8ecvwOOuqcSKA1fyihFAPnjYN0
    xM7/3QerH7YfE75oLVblrW6c5HezjS7M2YG2Xa7dZj4vwp+lD53LesjmIDwQiGpn
    dnouKyIbPClw8VZVMLn0Wcf4OjRJ1T2VooRsosXPCMKToI2dh58DLEGzMCUpTFd9
    uc/IqbzgtQIDAQABo4HMMIHJMB0GA1UdDgQWBBTlWS+etT6aN4l+JUXVKbCy2wHq
    vTAfBgNVHSMEGDAWgBTlWS+etT6aN4l+JUXVKbCy2wHqvTBEBgNVHREEPTA7ghNk
    ZXZ0b3lzLmV4YW1wbGUuY29tgg0qLmV4YW1wbGUuY29thwTAqAEKgQ9kZXZAZXhh
    bXBsZS5jb20wDgYDVR0PAQH/BAQDAgWgMB0GA1UdJQQWMBQGCCsGAQUFBwMBBggr
    BgEFBQcDAjASBgNVHRMBAf8ECDAGAQH/AgEBMA0GCSqGSIb3DQEBCwUAA4IBAQAR
    MLvvmPz3W/NtuNbn2K3ELf29l2Jib0e2kqjRxDvJEreAj9vllC4HkCO1Qr4Vs20E
    +yKkjj3PaS0U8WZ0dWyXFOdB5jH0fJeAuwYFs3t9obGgZvo691KGGK4s/h2KDYeo
    FruwXbhY6wTMSGaxwqQIGGpf2WoCiahA/Ez56FYypXiHTdGw1+VbAPgyw6wsTj+s
    wNyl6bkZSffI4CP9UkXO8gipA4z7wDLM+w+EpErU0nGDo0dLhFnmdmtfr1Uv+e84
    C+hxbcPU4k//BFtCln7rNT4GH5FCneJMh1Gx1AZ78NPcfzXfou+Jyfym7cLNiRCD
    TkNR5+RvG9XBWajGtVAd
    -----END CERTIFICATE-----
    """
}
