import Foundation
import CommonCrypto
import CryptoKit
import Security

// MARK: - CommonCrypto 常量（C enum 在 Swift 中导入为 Int，需显式转成对应的 UInt32 类型别名）

private let ccAESModeECB = CCMode(kCCModeECB)
private let ccAESModeCBC = CCMode(kCCModeCBC)
private let ccAESModeCTR = CCMode(kCCModeCTR)
private let ccAESModeCFB = CCMode(kCCModeCFB)
private let ccAESModeOFB = CCMode(kCCModeOFB)
private let ccAESOptCTRBE = CCModeOptions(kCCModeOptionCTR_BE)
private let ccAESPaddingPKCS7 = CCPadding(ccPKCS7Padding)
private let ccAESPaddingNone = CCPadding(ccNoPadding)
private let ccAESOpEncrypt = CCOperation(kCCEncrypt)
private let ccAESOpDecrypt = CCOperation(kCCDecrypt)
private let ccAESAlgorithm = CCAlgorithm(kCCAlgorithmAES)
private let ccAESSuccess = CCCryptorStatus(kCCSuccess)

// MARK: - 选项枚举

enum AESMode: String, CaseIterable {
    case ecb = "ECB"
    case cbc = "CBC"
    case ctr = "CTR"
    case cfb = "CFB"
    case ofb = "OFB"

    var ccMode: CCMode {
        switch self {
        case .ecb: return ccAESModeECB
        case .cbc: return ccAESModeCBC
        case .ctr: return ccAESModeCTR
        case .cfb: return ccAESModeCFB
        case .ofb: return ccAESModeOFB
        }
    }

    /// ECB 不需要 IV；其余模式都需要 16 字节 IV。
    var usesIV: Bool { self != .ecb }

    /// CTR / CFB / OFB 是流模式，无分组填充概念。
    var isStream: Bool {
        switch self {
        case .ctr, .cfb, .ofb: return true
        case .ecb, .cbc: return false
        }
    }

    var ccOptions: CCModeOptions {
        self == .ctr ? ccAESOptCTRBE : 0
    }
}

enum AESPadding: String, CaseIterable {
    case pkcs7 = "PKCS7"
    case none = "NoPadding"
    case zero = "ZeroPadding"

    /// 流模式不支持任何分组填充；PKCS7 在流模式下自动降级为无填充。
    func ccPadding(mode: AESMode) -> CCPadding {
        if mode.isStream || self != .pkcs7 { return ccAESPaddingNone }
        return ccAESPaddingPKCS7
    }
}

enum AESKeySize: String, CaseIterable {
    case bits128 = "128bits"
    case bits192 = "192bits"
    case bits256 = "256bits"

    var byteCount: Int {
        switch self {
        case .bits128: return 16
        case .bits192: return 24
        case .bits256: return 32
        }
    }
    var label: String { rawValue }
}

enum AESContentEncoding: String, CaseIterable {
    case utf8 = "UTF-8"
    case hex = "Hex"
    case base64 = "Base64"
}

enum AESOutputFormat: String, CaseIterable {
    case auto = "Auto-detect"
    case base64 = "Base64"
    case hex = "Hex"
}

enum AESError: Error, CustomStringConvertible, Equatable {
    case invalidKeyLength(expected: Int, actual: Int)
    case invalidIVLength(actual: Int)
    case invalidHex
    case invalidBase64
    case blockAlignment(blockSize: Int)
    case cryptorFailed(Int)
    case noValidDecryption

    var description: String {
        switch self {
        case let .invalidKeyLength(expected, actual):
            return "密钥长度需要 \(expected) 字节（\(expected * 8) bits），当前 \(actual) 字节"
        case let .invalidIVLength(actual):
            return "IV 长度需要 16 字节，当前 \(actual) 字节"
        case .invalidHex:
            return "不是合法的十六进制字符串（需要偶数位 0-9 / A-F）"
        case .invalidBase64:
            return "不是合法的 Base64 字符串"
        case let .blockAlignment(blockSize):
            return "明文长度必须是 \(blockSize) 字节的整数倍（当前填充方式下）"
        case let .cryptorFailed(status):
            return "AES 运算失败（CommonCrypto 状态 \(status)），通常是密钥、IV、模式或填充不匹配"
        case .noValidDecryption:
            return "无法解密：请检查密钥、IV、模式与填充是否和加密时一致"
        }
    }
}

// MARK: - 核心运算

enum AES {
    static let blockSize = kCCBlockSizeAES128

    /// AES 加密。ECB / CBC / CTR / CFB / OFB 共用 CCCryptorCreateWithMode。
    static func encrypt(
        _ plaintext: Data,
        key: Data,
        iv: Data,
        mode: AESMode,
        padding: AESPadding
    ) throws -> Data {
        let keyLength = key.count
        guard [16, 24, 32].contains(keyLength) else {
            throw AESError.invalidKeyLength(expected: 16, actual: keyLength)
        }
        if mode.usesIV {
            guard iv.count == blockSize else { throw AESError.invalidIVLength(actual: iv.count) }
        }

        // PKCS7 交给 CommonCrypto；ZeroPadding 手工补 0x00；NoPadding 要求对齐。
        var payload = plaintext
        let ccPadding: CCPadding = padding.ccPadding(mode: mode)
        if ccPadding == ccNoPadding && padding == .zero {
            let remainder = payload.count % blockSize
            if remainder != 0 {
                payload.append(contentsOf: repeatElement(0, count: blockSize - remainder))
            }
        } else if ccPadding == ccNoPadding && padding == .none {
            let remainder = payload.count % blockSize
            if remainder != 0 || payload.isEmpty {
                throw AESError.blockAlignment(blockSize: blockSize)
            }
        }

        return try run(
            op: ccAESOpEncrypt,
            mode: mode,
            padding: ccPadding,
            key: key,
            iv: iv,
            input: payload
        )
    }

    /// AES 解密。PKCS7 由 CommonCrypto 校验并去除；ZeroPadding 去除尾部 0x00。
    static func decrypt(
        _ ciphertext: Data,
        key: Data,
        iv: Data,
        mode: AESMode,
        padding: AESPadding
    ) throws -> Data {
        let keyLength = key.count
        guard [16, 24, 32].contains(keyLength) else {
            throw AESError.invalidKeyLength(expected: 16, actual: keyLength)
        }
        if mode.usesIV {
            guard iv.count == blockSize else { throw AESError.invalidIVLength(actual: iv.count) }
        }
        if !mode.isStream && padding != .pkcs7 && ciphertext.count % blockSize != 0 {
            throw AESError.blockAlignment(blockSize: blockSize)
        }

        var output = try run(
            op: ccAESOpDecrypt,
            mode: mode,
            padding: padding.ccPadding(mode: mode),
            key: key,
            iv: iv,
            input: ciphertext
        )
        if padding == .zero {
            // ZeroPadding 约定：去掉尾部填充的 0x00。
            while output.last == 0 { output.removeLast() }
        }
        return output
    }

    private static func run(
        op: CCOperation,
        mode: AESMode,
        padding: CCPadding,
        key: Data,
        iv: Data,
        input: Data
    ) throws -> Data {
        var cryptor: CCCryptorRef?
        let created = key.withUnsafeBytes { keyRaw in
            iv.withUnsafeBytes { ivRaw in
                CCCryptorCreateWithMode(
                    op,
                    mode.ccMode,
                    ccAESAlgorithm,
                    padding,
                    mode.usesIV ? ivRaw.baseAddress : nil,
                    keyRaw.baseAddress,
                    key.count,
                    nil,
                    0,
                    0,
                    mode.ccOptions,
                    &cryptor
                )
            }
        }
        guard created == ccAESSuccess, let cryptor else {
            throw AESError.cryptorFailed(Int(created))
        }
        defer { CCCryptorRelease(cryptor) }

        let outCapacity = CCCryptorGetOutputLength(cryptor, input.count, true)
        var out = Data(count: outCapacity)
        var produced = 0
        let status: CCCryptorStatus = out.withUnsafeMutableBytes { outRaw in
            input.withUnsafeBytes { inRaw in
                var written = 0
                let update = CCCryptorUpdate(
                    cryptor,
                    inRaw.baseAddress,
                    input.count,
                    outRaw.baseAddress,
                    outCapacity,
                    &written
                )
                guard update == ccAESSuccess else { return update }
                produced += written

                let final = CCCryptorFinal(
                    cryptor,
                    outRaw.baseAddress?.advanced(by: produced),
                    outCapacity - produced,
                    &written
                )
                guard final == ccAESSuccess else { return final }
                produced += written
                return ccAESSuccess
            }
        }
        guard status == ccAESSuccess else { throw AESError.cryptorFailed(Int(status)) }
        out.count = produced
        return out
    }

    // MARK: - 密钥与 IV 解析

    /// SHA-256 派生固定长度密钥，便于直接输入任意口令。
    static func deriveKey(from password: String, size: AESKeySize) -> Data {
        let digest = SHA256.hash(data: Data(password.utf8))
        return Data(Array(digest.prefix(size.byteCount)))
    }

    static func resolveKey(
        _ raw: String,
        size: AESKeySize,
        isHex: Bool,
        deriveFromPassword: Bool
    ) throws -> Data {
        if deriveFromPassword {
            guard !raw.isEmpty else {
                throw AESError.invalidKeyLength(expected: size.byteCount, actual: 0)
            }
            return deriveKey(from: raw, size: size)
        }
        let bytes = try isHex ? parseHex(raw) : Data(raw.utf8)
        guard bytes.count == size.byteCount else {
            throw AESError.invalidKeyLength(expected: size.byteCount, actual: bytes.count)
        }
        return bytes
    }

    /// 留空表示全 0 IV（与常见在线工具 / crypto-js 默认行为一致）。
    static func resolveIV(_ raw: String, isHex: Bool) throws -> Data {
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return Data(repeating: 0, count: blockSize)
        }
        let bytes = try isHex ? parseHex(raw) : Data(raw.utf8)
        guard bytes.count == blockSize else {
            throw AESError.invalidIVLength(actual: bytes.count)
        }
        return bytes
    }

    static func randomKeyHex(size: AESKeySize) -> String {
        var bytes = [UInt8](repeating: 0, count: size.byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02X", $0) }.joined()
    }

    static func randomIVHex() -> String {
        var bytes = [UInt8](repeating: 0, count: blockSize)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02X", $0) }.joined()
    }

    // MARK: - 文本编码 / 密文格式

    static func parseContent(_ text: String, encoding: AESContentEncoding) throws -> Data {
        switch encoding {
        case .utf8:
            return Data(text.utf8)
        case .hex:
            return try parseHex(text)
        case .base64:
            return try parseBase64(text)
        }
    }

    static func formatContent(_ data: Data, encoding: AESContentEncoding) -> String {
        switch encoding {
        case .utf8:
            return String(data: data, encoding: .utf8) ?? hexString(data)
        case .hex:
            return hexString(data)
        case .base64:
            return data.base64EncodedString()
        }
    }

    /// 解析密文输入；`.auto` 按可能格式依次尝试，返回第一个成功解码的候选。
    static func parseCiphertextCandidates(_ text: String, format: AESOutputFormat) throws -> [Data] {
        let compact = text.components(separatedBy: .whitespacesAndNewlines).joined()
        guard !compact.isEmpty else { return [] }
        switch format {
        case .base64:
            return [try parseBase64(compact)]
        case .hex:
            return [try parseHex(compact)]
        case .auto:
            var candidates: [Data] = []
            if let hex = try? parseHex(compact) { candidates.append(hex) }
            if let b64 = try? parseBase64(compact), !candidates.contains(b64) { candidates.append(b64) }
            guard !candidates.isEmpty else { throw AESError.invalidBase64 }
            return candidates
        }
    }

    static func formatCiphertext(_ data: Data, format: AESOutputFormat) -> String {
        switch format {
        case .hex:
            return hexString(data)
        case .base64, .auto:
            return data.base64EncodedString()
        }
    }

    // MARK: - 十六进制与 Base64

    static func parseHex(_ raw: String) throws -> Data {
        let compact = raw.components(separatedBy: .whitespacesAndNewlines).joined()
            .replacingOccurrences(of: "0x", with: "")
            .replacingOccurrences(of: "0X", with: "")
        guard compact.count % 2 == 0 else { throw AESError.invalidHex }
        var bytes = [UInt8]()
        bytes.reserveCapacity(compact.count / 2)
        var index = compact.startIndex
        while index < compact.endIndex {
            let next = compact.index(index, offsetBy: 2)
            guard let byte = UInt8(compact[index..<next], radix: 16) else {
                throw AESError.invalidHex
            }
            bytes.append(byte)
            index = next
        }
        return Data(bytes)
    }

    static func hexString(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined()
    }

    private static func parseBase64(_ raw: String) throws -> Data {
        let compact = raw.components(separatedBy: .whitespacesAndNewlines).joined()
        let padded = compact.padding(toLength: ((compact.count + 3) / 4) * 4, withPad: "=", startingAt: 0)
        guard let data = Data(base64Encoded: padded) else { throw AESError.invalidBase64 }
        return data
    }
}
