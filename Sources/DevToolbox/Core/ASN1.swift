import Foundation

/// 极简 ASN.1 DER 解析器，只为解析 X.509 证书服务。
///
/// 证书是 DER 编码的 TLV 树：tag + length + value。这里把整棵树一次性建好，
/// 上层按标签取字段即可；遇到截断、非 DER 长度或嵌套过深直接报错，不做
/// 容错猜测——半解析出的证书比报错更危险。
enum ASN1Error: Error, CustomStringConvertible {
    case truncated
    case invalidLength
    case invalidTag
    case depthExceeded
    case trailingData

    var description: String {
        switch self {
        case .truncated: return "ASN.1 数据被截断"
        case .invalidLength: return "ASN.1 长度字段非法（不支持不定长编码）"
        case .invalidTag: return "ASN.1 标签编码非法"
        case .depthExceeded: return "ASN.1 嵌套层数过深"
        case .trailingData: return "ASN.1 数据末尾有多余内容"
        }
    }
}

struct ASN1Node {
    /// 0 = universal，1 = application，2 = context-specific，3 = private。
    let tagClass: UInt8
    let tagNumber: Int
    let isConstructed: Bool
    /// 内容字节（不含 tag/length）。构造类型时即子节点拼起来的原始字节。
    let value: [UInt8]
    let children: [ASN1Node]
    /// 完整 TLV 字节。
    let raw: [UInt8]
    /// 在原数据中的起始偏移。
    let offset: Int

    var isUniversal: Bool { tagClass == 0 }
    var isContext: Bool { tagClass == 2 }

    var stringValue: String { String(decoding: value, as: UTF8.self) }

    var boolValue: Bool { value.contains { $0 != 0 } }

    var hexString: String {
        value.map { String(format: "%02X", $0) }.joined()
    }

    var integerBytes: [UInt8] { value }

    /// 证书里的整数都很小，溢出返回 nil 而不是截断。
    var integerValue: Int64? {
        guard !value.isEmpty, value.count <= 8 else { return nil }
        var result: Int64 = (value[0] & 0x80) != 0 ? -1 : 0
        for byte in value {
            result = (result << 8) | Int64(byte)
        }
        return result
    }

    /// BIT STRING 的内容：首字节是未使用位数，其余是有效字节。
    var bitString: (unusedBits: Int, bytes: [UInt8])? {
        guard !value.isEmpty else { return nil }
        return (Int(value[0]), Array(value.dropFirst()))
    }

    var oidValue: String? {
        guard isUniversal, tagNumber == 6 else { return nil }
        return ASN1Node.decodeOID(value)
    }

    static func decodeOID(_ bytes: [UInt8]) -> String {
        guard let first = bytes.first else { return "" }
        let firstArc: UInt64 = first < 40 ? 0 : (first < 80 ? 1 : 2)
        let secondArc: UInt64 = UInt64(first) - 40 * firstArc
        var parts: [String] = ["\(firstArc)", "\(secondArc)"]
        var current: UInt64 = 0
        for byte in bytes.dropFirst() {
            current = (current << 7) | UInt64(byte & 0x7F)
            if byte & 0x80 == 0 {
                parts.append("\(current)")
                current = 0
            }
        }
        return parts.joined(separator: ".")
    }
}

enum ASN1 {
    /// 解析单个 DER 节点，要求整个输入恰好被用完。
    static func parse(_ data: Data) throws -> ASN1Node {
        let bytes = [UInt8](data)
        var offset = 0
        let node = try parseNode(bytes, at: &offset, depth: 0)
        guard offset == bytes.count else { throw ASN1Error.trailingData }
        return node
    }

    /// 解析单个 DER 节点，允许末尾有剩余数据。
    static func parsePrefix(_ bytes: [UInt8], at start: Int = 0) throws -> ASN1Node {
        var offset = start
        return try parseNode(bytes, at: &offset, depth: 0)
    }

    static func parse(_ bytes: [UInt8]) throws -> ASN1Node {
        var offset = 0
        let node = try parseNode(bytes, at: &offset, depth: 0)
        guard offset == bytes.count else { throw ASN1Error.trailingData }
        return node
    }

    private static func parseNode(_ bytes: [UInt8], at offset: inout Int, depth: Int) throws -> ASN1Node {
        guard depth < 64 else { throw ASN1Error.depthExceeded }
        let start = offset
        guard offset < bytes.count else { throw ASN1Error.truncated }

        let first = bytes[offset]
        offset += 1
        let tagClass = first >> 6
        let isConstructed = (first & 0x20) != 0
        var tagNumber = Int(first & 0x1F)
        if tagNumber == 0x1F {
            tagNumber = 0
            var count = 0
            while true {
                guard offset < bytes.count else { throw ASN1Error.truncated }
                let byte = bytes[offset]
                offset += 1
                tagNumber = (tagNumber << 7) | Int(byte & 0x7F)
                count += 1
                if byte & 0x80 == 0 { break }
                guard count < 5 else { throw ASN1Error.invalidTag }
            }
        }

        guard offset < bytes.count else { throw ASN1Error.truncated }
        let lengthByte = bytes[offset]
        offset += 1
        var length = 0
        if lengthByte & 0x80 == 0 {
            length = Int(lengthByte)
        } else {
            let count = Int(lengthByte & 0x7F)
            // DER 不允许不定长（0x80）。
            guard count > 0, count <= 4 else { throw ASN1Error.invalidLength }
            guard offset + count <= bytes.count else { throw ASN1Error.truncated }
            for _ in 0..<count {
                length = (length << 8) | Int(bytes[offset])
                offset += 1
            }
        }

        guard length >= 0, offset + length <= bytes.count else { throw ASN1Error.truncated }
        let contentStart = offset
        let contentEnd = offset + length
        let value = Array(bytes[contentStart..<contentEnd])

        var children: [ASN1Node] = []
        if isConstructed {
            var childOffset = contentStart
            while childOffset < contentEnd {
                let child = try parseNode(bytes, at: &childOffset, depth: depth + 1)
                guard childOffset <= contentEnd else { throw ASN1Error.truncated }
                children.append(child)
            }
        }

        offset = contentEnd
        return ASN1Node(
            tagClass: tagClass,
            tagNumber: tagNumber,
            isConstructed: isConstructed,
            value: value,
            children: children,
            raw: Array(bytes[start..<contentEnd]),
            offset: start
        )
    }
}
