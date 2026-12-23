import Foundation
import CryptoKit

enum X509Error: Error, CustomStringConvertible {
    case noCertificate
    case unsupportedPEM(String)
    case invalidBase64
    case notASequence
    case missingField(String)
    case parseFailed(String)

    var description: String {
        switch self {
        case .noCertificate:
            return "没有找到证书。请粘贴 PEM（-----BEGIN CERTIFICATE-----）或 DER 的 Base64"
        case .unsupportedPEM(let label):
            return "只支持 X.509 证书（\(label)），不是证书 PEM"
        case .invalidBase64:
            return "证书内容不是合法的 Base64 / DER"
        case .notASequence:
            return "不是有效的 X.509 证书（顶层不是 ASN.1 SEQUENCE）"
        case .missingField(let field):
            return "证书缺少必要字段：\(field)"
        case .parseFailed(let reason):
            return "证书解析失败：\(reason)"
        }
    }
}

/// X.509 v1/v3 证书模型。解析结果只读，指纹按需计算。
struct X509Certificate {
    struct Attribute {
        let oid: String
        /// 短名，如 CN / O / C；未知 OID 用点分数字。
        let name: String
        let value: String
    }

    struct Extension {
        let oid: String
        let name: String
        let critical: Bool
        let value: String
    }

    let der: Data
    let version: Int
    let serialHex: String
    let serialDecimal: String
    let signatureAlgorithmOID: String
    let signatureAlgorithmName: String
    let issuer: [Attribute]
    let subject: [Attribute]
    let notBefore: Date
    let notAfter: Date
    let publicKeyAlgorithmOID: String
    let publicKeyAlgorithmName: String
    let publicKeyBits: Int?
    let publicKeyDetail: String
    let extensions: [Extension]
    let signatureByteCount: Int

    // MARK: - 展示辅助

    var subjectString: String {
        subject.map { "\($0.name)=\($0.value)" }.joined(separator: ", ")
    }

    var issuerString: String {
        issuer.map { "\($0.name)=\($0.value)" }.joined(separator: ", ")
    }

    var commonName: String? {
        subject.first { $0.name == "CN" }?.value
    }

    var organization: String? {
        subject.first { $0.name == "O" }?.value
    }

    func extensionValue(oid: String) -> String? {
        extensions.first { $0.oid == oid }?.value
    }

    func isCA() -> Bool {
        guard let value = extensionValue(oid: OID.basicConstraints) else { return false }
        return value.hasPrefix("CA: TRUE")
    }

    var subjectAltNames: [String] {
        guard let value = extensionValue(oid: OID.subjectAltName) else { return [] }
        return value.components(separatedBy: ", ").filter { !$0.isEmpty }
    }

    func validityText(at date: Date = Date()) -> String {
        if date < notBefore {
            let days = Calendar.current.dateComponents([.day], from: date, to: notBefore).day ?? 0
            return "尚未生效（还有 \(max(0, days)) 天）"
        }
        if date > notAfter {
            let days = Calendar.current.dateComponents([.day], from: notAfter, to: date).day ?? 0
            return "已过期（已过 \(max(0, days)) 天）"
        }
        let days = Calendar.current.dateComponents([.day], from: date, to: notAfter).day ?? 0
        return "有效（剩余 \(days) 天）"
    }

    func sha256Fingerprint() -> String { Self.colonHex(Array(SHA256.hash(data: der))) }
    func sha1Fingerprint() -> String { Self.colonHex(Array(Insecure.SHA1.hash(data: der))) }
    func md5Fingerprint() -> String { Self.colonHex(Array(Insecure.MD5.hash(data: der))) }
    func sha256Base64() -> String { Data(SHA256.hash(data: der)).base64EncodedString() }

    static func colonHex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    static func utcDateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss 'UTC'"
        return formatter.string(from: date)
    }

    static func localDateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss xxx"
        return formatter.string(from: date)
    }

    // MARK: - PEM / DER 入口

    static func pem(from der: Data) -> String {
        let base64 = der.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        return "-----BEGIN CERTIFICATE-----\n\(base64)\n-----END CERTIFICATE-----"
    }

    static func parseAll(_ text: String) throws -> [X509Certificate] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw X509Error.noCertificate }

        let begin = "-----BEGIN CERTIFICATE-----"
        let end = "-----END CERTIFICATE-----"

        if trimmed.contains(begin) {
            var certs: [X509Certificate] = []
            let chunks = trimmed.components(separatedBy: begin).dropFirst()
            for chunk in chunks {
                guard let endRange = chunk.range(of: end) else {
                    throw X509Error.parseFailed("PEM 缺少结束标记 -----END CERTIFICATE-----")
                }
                let body = chunk[..<endRange.lowerBound]
                    .components(separatedBy: .whitespacesAndNewlines)
                    .joined()
                guard let der = Data(base64Encoded: body), !der.isEmpty else {
                    throw X509Error.invalidBase64
                }
                certs.append(try parse(der: der))
            }
            guard !certs.isEmpty else { throw X509Error.noCertificate }
            return certs
        }

        if trimmed.contains("-----BEGIN ") {
            if let line = trimmed.split(separator: "\n").first {
                throw X509Error.unsupportedPEM(String(line))
            }
            throw X509Error.noCertificate
        }

        // 裸 Base64（PEM 去掉了头尾）或 DER 字节。
        let compact = trimmed.components(separatedBy: .whitespacesAndNewlines).joined()
        if let der = Data(base64Encoded: compact), !der.isEmpty, der.first == 0x30 {
            return [try parse(der: der)]
        }
        if let raw = trimmed.data(using: .utf8), raw.first == 0x30 {
            return [try parse(der: raw)]
        }
        throw X509Error.invalidBase64
    }

    static func parseAll(data: Data) throws -> [X509Certificate] {
        guard !data.isEmpty else { throw X509Error.noCertificate }
        if let text = String(data: data, encoding: .utf8), text.contains("-----BEGIN ") {
            return try parseAll(text)
        }
        return [try parse(der: data)]
    }

    static func parse(der: Data) throws -> X509Certificate {
        let root: ASN1Node
        do {
            root = try ASN1.parse(der)
        } catch {
            throw X509Error.parseFailed("\(error)")
        }
        guard root.isUniversal, root.tagNumber == 16, root.children.count >= 3 else {
            throw X509Error.notASequence
        }
        let tbs = root.children[0]
        let outerAlg = root.children[1]
        let signature = root.children[2]
        guard tbs.isUniversal, tbs.tagNumber == 16 else { throw X509Error.notASequence }

        let fields = tbs.children
        var index = 0
        var version = 1
        if index < fields.count, fields[index].isContext, fields[index].tagNumber == 0 {
            if let inner = fields[index].children.first, let raw = inner.integerValue {
                version = Int(raw) + 1
            }
            index += 1
        }

        guard index < fields.count, fields[index].isUniversal, fields[index].tagNumber == 2 else {
            throw X509Error.missingField("serialNumber")
        }
        let serialBytes = fields[index].integerBytes
        index += 1

        guard index + 4 < fields.count else { throw X509Error.missingField("tbsCertificate 主体") }
        let tbsAlg = fields[index]
        index += 1
        let issuerNode = fields[index]
        index += 1
        let validityNode = fields[index]
        index += 1
        let subjectNode = fields[index]
        index += 1
        let spkiNode = fields[index]
        index += 1

        let validityChildren = validityNode.children
        guard validityChildren.count >= 2,
              let notBefore = parseTime(validityChildren[0]),
              let notAfter = parseTime(validityChildren[1]) else {
            throw X509Error.missingField("validity")
        }

        let outerOID = outerAlg.children.first?.oidValue ?? ""
        _ = tbsAlg

        let publicKey = parsePublicKey(spkiNode)

        var extensions: [Extension] = []
        for field in fields[index...] {
            if field.isContext, field.tagNumber == 3, let seq = field.children.first {
                extensions = parseExtensions(seq)
            }
        }

        let cleanSerial = serialBytes.drop(while: { $0 == 0 })
        let serialHex = cleanSerial.isEmpty
            ? "00"
            : cleanSerial.map { String(format: "%02X", $0) }.joined()

        return X509Certificate(
            der: der,
            version: version,
            serialHex: serialHex,
            serialDecimal: decimalString(from: serialBytes),
            signatureAlgorithmOID: outerOID,
            signatureAlgorithmName: signatureAlgorithmNames[outerOID] ?? outerOID,
            issuer: parseName(issuerNode),
            subject: parseName(subjectNode),
            notBefore: notBefore,
            notAfter: notAfter,
            publicKeyAlgorithmOID: publicKey.oid,
            publicKeyAlgorithmName: publicKey.name,
            publicKeyBits: publicKey.bits,
            publicKeyDetail: publicKey.detail,
            extensions: extensions,
            signatureByteCount: signature.value.count
        )
    }

    // MARK: - Name

    private static func parseName(_ node: ASN1Node) -> [Attribute] {
        var result: [Attribute] = []
        for rdn in node.children {
            for atv in rdn.children {
                guard atv.children.count >= 2, let oid = atv.children[0].oidValue else { continue }
                let value = decodeDirectoryString(atv.children[1])
                result.append(Attribute(
                    oid: oid,
                    name: attributeNames[oid] ?? oid,
                    value: value
                ))
            }
        }
        return result
    }

    private static func decodeDirectoryString(_ node: ASN1Node) -> String {
        guard node.isUniversal else { return node.stringValue }
        switch node.tagNumber {
        case 30: // BMPString（UTF-16BE）
            let units = stride(from: 0, to: node.value.count - 1, by: 2).map { index -> UInt16 in
                (UInt16(node.value[index]) << 8) | UInt16(node.value[index + 1])
            }
            return String(decoding: units, as: UTF16.self)
        case 28: // UniversalString（UTF-32BE）
            var scalars = String.UnicodeScalarView()
            for index in stride(from: 0, to: node.value.count - 3, by: 4) {
                let value = (UInt32(node.value[index]) << 24)
                    | (UInt32(node.value[index + 1]) << 16)
                    | (UInt32(node.value[index + 2]) << 8)
                    | UInt32(node.value[index + 3])
                scalars.append(Unicode.Scalar(value) ?? Unicode.Scalar(0xFFFD)!)
            }
            return String(scalars)
        case 20: // TeletexString：按 Latin-1 近似
            return String(bytes: node.value, encoding: .isoLatin1) ?? ""
        default:
            if let text = String(bytes: node.value, encoding: .utf8) { return text }
            return node.value.map { String(format: "%02X", $0) }.joined()
        }
    }

    // MARK: - Time

    private static func parseTime(_ node: ASN1Node) -> Date? {
        let text = node.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let chars = Array(text)
        guard !chars.isEmpty else { return nil }

        func number(_ range: Range<Int>) -> Int? {
            guard range.lowerBound >= 0, range.upperBound <= chars.count else { return nil }
            return Int(String(chars[range]))
        }

        if node.isUniversal, node.tagNumber == 23 { // UTCTime
            guard let yy = number(0..<2), let month = number(2..<4), let day = number(4..<6),
                  let hour = number(6..<8), let minute = number(8..<10) else { return nil }
            let year = yy < 50 ? 2000 + yy : 1900 + yy
            let second = chars.count >= 12 ? (number(10..<12) ?? 0) : 0
            return utcDate(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        }

        if node.isUniversal, node.tagNumber == 24 { // GeneralizedTime
            guard let year = number(0..<4), let month = number(4..<6), let day = number(6..<8),
                  let hour = number(8..<10), let minute = number(10..<12) else { return nil }
            let second = chars.count >= 14 ? (number(12..<14) ?? 0) : 0
            return utcDate(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        }
        return nil
    }

    private static func utcDate(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        return calendar.date(from: components)
    }

    // MARK: - Public Key

    private struct PublicKeyInfo {
        let oid: String
        let name: String
        let bits: Int?
        let detail: String
    }

    private static func parsePublicKey(_ spki: ASN1Node) -> PublicKeyInfo {
        guard spki.children.count >= 2 else {
            return PublicKeyInfo(oid: "", name: "未知", bits: nil, detail: "无法解析")
        }
        let alg = spki.children[0]
        let keyBitString = spki.children[1]
        let oid = alg.children.first?.oidValue ?? ""
        let params = alg.children.count > 1 ? alg.children[1] : nil
        let keyBytes = keyBitString.bitString?.bytes ?? []

        switch oid {
        case "1.2.840.113549.1.1.1": // RSA
            if let rsa = try? ASN1.parse(keyBytes), rsa.children.count >= 2 {
                let modulus = Array(rsa.children[0].value.drop(while: { $0 == 0 }))
                let bits = modulus.isEmpty
                    ? 0
                    : (modulus.count - 1) * 8 + (8 - modulus[0].leadingZeroBitCount)
                let exponent = rsa.children[1].integerValue.map { "\($0)" } ?? "?"
                return PublicKeyInfo(
                    oid: oid,
                    name: "RSA",
                    bits: bits,
                    detail: "RSA \(bits) 位，e = \(exponent)"
                )
            }
            return PublicKeyInfo(oid: oid, name: "RSA", bits: nil, detail: "RSA（公钥结构无法解析）")

        case "1.2.840.10045.2.1": // EC
            let curveOID = params?.oidValue ?? ""
            let curve = curveNames[curveOID] ?? (curveOID.isEmpty ? "未知曲线" : curveOID)
            let bits = curveBits[curveOID]
            let detail = "EC \(curve)" + (bits.map { "（\($0) 位）" } ?? "") + "，公钥点 \(keyBytes.count) 字节"
            return PublicKeyInfo(oid: oid, name: "EC", bits: bits, detail: detail)

        case "1.3.101.112":
            return PublicKeyInfo(oid: oid, name: "Ed25519", bits: 256, detail: "Ed25519（256 位）")
        case "1.3.101.113":
            return PublicKeyInfo(oid: oid, name: "Ed448", bits: 456, detail: "Ed448（456 位）")
        case "1.2.840.10040.4.1":
            return PublicKeyInfo(oid: oid, name: "DSA", bits: nil, detail: "DSA（\(keyBytes.count) 字节）")
        default:
            return PublicKeyInfo(
                oid: oid,
                name: oid.isEmpty ? "未知" : oid,
                bits: nil,
                detail: "\(oid.isEmpty ? "未知算法" : oid)（公钥 \(keyBytes.count) 字节）"
            )
        }
    }

    // MARK: - Extensions

    private static func parseExtensions(_ seq: ASN1Node) -> [Extension] {
        var result: [Extension] = []
        for ext in seq.children {
            let kids = ext.children
            guard let oid = kids.first?.oidValue else { continue }
            var critical = false
            var valueNode: ASN1Node?
            for kid in kids.dropFirst() {
                if kid.isUniversal, kid.tagNumber == 1 {
                    critical = kid.boolValue
                } else if kid.isUniversal, kid.tagNumber == 4 {
                    valueNode = kid
                }
            }
            guard let valueNode else { continue }
            let formatted = formatExtension(oid: oid, der: valueNode.value)
            result.append(Extension(
                oid: oid,
                name: extensionNames[oid] ?? "未知扩展",
                critical: critical,
                value: formatted
            ))
        }
        return result
    }

    private static func formatExtension(oid: String, der: [UInt8]) -> String {
        guard let node = try? ASN1.parse(der) else {
            return "（内容无法解析）" + der.prefix(16).map { String(format: "%02X", $0) }.joined()
        }

        switch oid {
        case OID.basicConstraints:
            let isCA = node.children.first { $0.isUniversal && $0.tagNumber == 1 }?.boolValue ?? false
            let pathLen = node.children.first { $0.isUniversal && $0.tagNumber == 2 }?.integerValue
            if isCA {
                if let pathLen {
                    return "CA: TRUE，路径长度限制 \(pathLen)"
                }
                return "CA: TRUE"
            }
            return "CA: FALSE"

        case OID.keyUsage:
            guard let bits = node.bitString else { return "" }
            var names: [String] = []
            for index in 0..<keyUsageNames.count {
                let byteIndex = index / 8
                guard byteIndex < bits.bytes.count else { break }
                let bit = (bits.bytes[byteIndex] >> (7 - index % 8)) & 1
                if bit == 1 { names.append(keyUsageNames[index]) }
            }
            return names.isEmpty ? "（无）" : names.joined(separator: "、")

        case OID.extendedKeyUsage:
            let values = node.children.compactMap { $0.oidValue }.map { ekuNames[$0] ?? $0 }
            return values.isEmpty ? "（无）" : values.joined(separator: "、")

        case OID.subjectAltName:
            let values = node.children.map(formatGeneralName).filter { !$0.isEmpty }
            return values.isEmpty ? "（无）" : values.joined(separator: ", ")

        case OID.subjectKeyIdentifier:
            return colonHex(node.value)

        case OID.authorityKeyIdentifier:
            if let keyId = node.children.first(where: { $0.isContext && $0.tagNumber == 0 }) {
                return colonHex(keyId.value)
            }
            return "（无 keyIdentifier）"

        case OID.certificatePolicies:
            var policies: [String] = []
            for info in node.children {
                guard let policyOID = info.children.first?.oidValue else { continue }
                policies.append(policyOID == "2.5.29.32.0" ? "任意策略 (anyPolicy)" : policyOID)
            }
            return policies.isEmpty ? "（无）" : policies.joined(separator: "、")

        case OID.crlDistributionPoints:
            let uris = collectContextStrings(node, tag: 6)
            return uris.isEmpty ? "（无 URI）" : uris.joined(separator: "、")

        case OID.authorityInfoAccess:
            var entries: [String] = []
            for desc in node.children {
                guard desc.children.count >= 2, let method = desc.children[0].oidValue else { continue }
                let label: String
                switch method {
                case "1.3.6.1.5.5.7.48.1": label = "OCSP"
                case "1.3.6.1.5.5.7.48.2": label = "CA Issuers"
                default: label = method
                }
                let location = formatGeneralName(desc.children[1])
                entries.append("\(label): \(location)")
            }
            return entries.isEmpty ? "（无）" : entries.joined(separator: "；")

        default:
            let preview = der.prefix(24).map { String(format: "%02X", $0) }.joined()
            return "（未解析）\(preview)\(der.count > 24 ? "…" : "")"
        }
    }

    private static func formatGeneralName(_ node: ASN1Node) -> String {
        guard node.isContext else { return node.stringValue }
        switch node.tagNumber {
        case 1: return "邮箱:\(node.stringValue)"
        case 2: return "DNS:\(node.stringValue)"
        case 6: return "URI:\(node.stringValue)"
        case 7: return "IP:\(formatIP(node.value))"
        case 4:
            if let name = node.children.first {
                let text = parseName(name).map { "\($0.name)=\($0.value)" }.joined(separator: ", ")
                return "目录:\(text)"
            }
            return "目录"
        case 0:
            return "otherName"
        default:
            return "GeneralName[\(node.tagNumber)]"
        }
    }

    private static func formatIP(_ bytes: [UInt8]) -> String {
        if bytes.count == 4 {
            return bytes.map { "\($0)" }.joined(separator: ".")
        }
        if bytes.count == 16 {
            var groups: [String] = []
            for index in stride(from: 0, to: 16, by: 2) {
                groups.append(String(format: "%x", (Int(bytes[index]) << 8) | Int(bytes[index + 1])))
            }
            return groups.joined(separator: ":")
        }
        return bytes.map { String(format: "%02X", $0) }.joined()
    }

    private static func collectContextStrings(_ node: ASN1Node, tag: Int) -> [String] {
        var result: [String] = []
        if node.isContext, node.tagNumber == tag, !node.isConstructed {
            result.append(node.stringValue)
        }
        for child in node.children {
            result.append(contentsOf: collectContextStrings(child, tag: tag))
        }
        return result
    }

    // MARK: - 十进制序列号

    private static func decimalString(from bytes: [UInt8]) -> String {
        guard !bytes.isEmpty else { return "0" }
        var digits = [0]
        for byte in bytes {
            var carry = Int(byte)
            for index in 0..<digits.count {
                let value = digits[index] * 256 + carry
                digits[index] = value % 10
                carry = value / 10
            }
            while carry > 0 {
                digits.append(carry % 10)
                carry /= 10
            }
        }
        while digits.count > 1 && digits.last == 0 { digits.removeLast() }
        return digits.reversed().map(String.init).joined()
    }

    // MARK: - OID 表

    enum OID {
        static let basicConstraints = "2.5.29.19"
        static let keyUsage = "2.5.29.15"
        static let extendedKeyUsage = "2.5.29.37"
        static let subjectAltName = "2.5.29.17"
        static let subjectKeyIdentifier = "2.5.29.14"
        static let authorityKeyIdentifier = "2.5.29.35"
        static let certificatePolicies = "2.5.29.32"
        static let crlDistributionPoints = "2.5.29.31"
        static let authorityInfoAccess = "1.3.6.1.5.5.7.1.1"
    }

    private static let attributeNames: [String: String] = [
        "2.5.4.3": "CN",
        "2.5.4.6": "C",
        "2.5.4.7": "L",
        "2.5.4.8": "ST",
        "2.5.4.9": "STREET",
        "2.5.4.10": "O",
        "2.5.4.11": "OU",
        "2.5.4.5": "serialNumber",
        "2.5.4.4": "SN",
        "2.5.4.42": "GN",
        "2.5.4.12": "title",
        "1.2.840.113549.1.9.1": "E",
        "0.9.2342.19200300.100.1.25": "DC",
        "0.9.2342.19200300.100.1.1": "UID"
    ]

    private static let signatureAlgorithmNames: [String: String] = [
        "1.2.840.113549.1.1.4": "md5WithRSAEncryption",
        "1.2.840.113549.1.1.5": "sha1WithRSAEncryption",
        "1.2.840.113549.1.1.10": "RSASSA-PSS",
        "1.2.840.113549.1.1.11": "sha256WithRSAEncryption",
        "1.2.840.113549.1.1.12": "sha384WithRSAEncryption",
        "1.2.840.113549.1.1.13": "sha512WithRSAEncryption",
        "1.2.840.113549.1.1.14": "sha224WithRSAEncryption",
        "1.2.840.10045.4.1": "ecdsa-with-SHA1",
        "1.2.840.10045.4.3.2": "ecdsa-with-SHA256",
        "1.2.840.10045.4.3.3": "ecdsa-with-SHA384",
        "1.2.840.10045.4.3.4": "ecdsa-with-SHA512",
        "1.2.840.10040.4.3": "dsa-with-sha1",
        "2.16.840.1.101.3.4.3.2": "dsa-with-sha256",
        "1.3.101.112": "Ed25519",
        "1.3.101.113": "Ed448"
    ]

    private static let curveNames: [String: String] = [
        "1.2.840.10045.3.1.7": "prime256v1 (P-256)",
        "1.3.132.0.34": "secp384r1 (P-384)",
        "1.3.132.0.35": "secp521r1 (P-521)",
        "1.3.132.0.10": "secp256k1"
    ]

    private static let curveBits: [String: Int] = [
        "1.2.840.10045.3.1.7": 256,
        "1.3.132.0.34": 384,
        "1.3.132.0.35": 521,
        "1.3.132.0.10": 256
    ]

    private static let extensionNames: [String: String] = [
        "2.5.29.14": "主题密钥标识 (SKI)",
        "2.5.29.15": "密钥用法 (Key Usage)",
        "2.5.29.17": "主题备用名称 (SAN)",
        "2.5.29.18": "颁发者备用名称",
        "2.5.29.19": "基本约束 (Basic Constraints)",
        "2.5.29.30": "名称约束",
        "2.5.29.31": "CRL 分发点",
        "2.5.29.32": "证书策略",
        "2.5.29.35": "颁发者密钥标识 (AKI)",
        "2.5.29.37": "扩展密钥用法 (EKU)",
        "2.5.29.54": "禁止任意策略",
        "1.3.6.1.5.5.7.1.1": "颁发机构信息访问 (AIA)",
        "1.3.6.1.5.5.7.1.11": "主体信息访问"
    ]

    private static let keyUsageNames = [
        "数字签名", "不可否认", "密钥加密", "数据加密", "密钥协商",
        "证书签名", "CRL 签名", "仅加密", "仅解密"
    ]

    private static let ekuNames: [String: String] = [
        "1.3.6.1.5.5.7.3.1": "TLS 服务器认证",
        "1.3.6.1.5.5.7.3.2": "TLS 客户端认证",
        "1.3.6.1.5.5.7.3.3": "代码签名",
        "1.3.6.1.5.5.7.3.4": "邮件保护",
        "1.3.6.1.5.5.7.3.8": "时间戳",
        "1.3.6.1.5.5.7.3.9": "OCSP 签名",
        "2.5.29.37.0": "任意用途"
    ]
}
