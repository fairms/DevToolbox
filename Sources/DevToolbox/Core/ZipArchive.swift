import Foundation
import Compression

/// 最小 ZIP 读写实现，只为 xlsx / docx 服务。
///
/// 这两种格式本质都是「zip 里装一堆 XML」。macOS 的 Foundation 没有暴露
/// zip API，所以这里手写 central directory 的解析与拼装，压缩/解压交给
/// `Compression`——实测 `COMPRESSION_ZLIB` 输出的是 **raw deflate**（首字节
/// 不是 0x78），正好等同于 zip method 8 要求的格式，不需要自己实现 huffman。
///
/// 只支持单盘、非 ZIP64 的普通包。这类文档不会超过 4GB，遇到就明确报错，
/// 不静默出错值。
enum ZipError: Error, CustomStringConvertible {
    case notAZip
    case truncated
    case unsupported(String)

    var description: String {
        switch self {
        case .notAZip: return "不是有效的 zip 文件（xlsx / docx 应为 zip 容器）"
        case .truncated: return "文件不完整，可能下载或拷贝中断"
        case .unsupported(let reason): return "暂不支持：\(reason)"
        }
    }
}

enum ZipArchive {
    // MARK: - 常量

    private static let eocdSignature: UInt32 = 0x0605_4B50
    private static let centralSignature: UInt32 = 0x0201_4B50
    private static let localSignature: UInt32 = 0x0403_4B50

    private static let deflateMethod: UInt16 = 8
    private static let storeMethod: UInt16 = 0

    // MARK: - 读

    /// 解出所有文件，键是包内路径（如 `xl/worksheets/sheet1.xml`）。
    static func extract(_ archive: Data) throws -> [String: Data] {
        guard archive.count >= 22 else { throw ZipError.truncated }

        let eocd = try findEOCD(archive)
        let total = Int(try archive.littleEndian(at: eocd + 10, as: UInt16.self))
        let directoryOffset = Int(try archive.littleEndian(at: eocd + 16, as: UInt32.self))

        var result: [String: Data] = [:]
        var cursor = directoryOffset

        for _ in 0..<total {
            guard try archive.littleEndian(at: cursor, as: UInt32.self) == centralSignature else {
                throw ZipError.notAZip
            }

            let method = try archive.littleEndian(at: cursor + 10, as: UInt16.self)
            let compressedSize = try archive.littleEndian(at: cursor + 20, as: UInt32.self)
            let uncompressedSize = try archive.littleEndian(at: cursor + 24, as: UInt32.self)
            let nameLength = Int(try archive.littleEndian(at: cursor + 28, as: UInt16.self))
            let extraLength = Int(try archive.littleEndian(at: cursor + 30, as: UInt16.self))
            let commentLength = Int(try archive.littleEndian(at: cursor + 32, as: UInt16.self))
            let localOffset = Int(try archive.littleEndian(at: cursor + 42, as: UInt32.self))

            guard compressedSize != 0xFFFF_FFFF, uncompressedSize != 0xFFFF_FFFF else {
                throw ZipError.unsupported("ZIP64 格式")
            }

            let nameStart = cursor + 46
            guard nameStart + nameLength <= archive.count else { throw ZipError.truncated }
            let name = String(decoding: archive[nameStart..<(nameStart + nameLength)], as: UTF8.self)

            // 目录项本身不带数据，跳过。
            if !name.hasSuffix("/") {
                let data = try readEntry(
                    archive,
                    localOffset: localOffset,
                    method: method,
                    compressedSize: Int(compressedSize),
                    uncompressedSize: Int(uncompressedSize)
                )
                result[name] = data
            }

            cursor = nameStart + nameLength + extraLength + commentLength
        }

        return result
    }

    private static func findEOCD(_ archive: Data) throws -> Int {
        // EOCD 至少 22 字节，后面可能跟最多 65535 字节的注释，从尾部往前找。
        let minimum = max(0, archive.count - 22 - 65_535)
        var index = archive.count - 22
        while index >= minimum {
            if (try? archive.littleEndian(at: index, as: UInt32.self)) == eocdSignature {
                return index
            }
            index -= 1
        }
        throw ZipError.notAZip
    }

    private static func readEntry(
        _ archive: Data,
        localOffset: Int,
        method: UInt16,
        compressedSize: Int,
        uncompressedSize: Int
    ) throws -> Data {
        guard try archive.littleEndian(at: localOffset, as: UInt32.self) == localSignature else {
            throw ZipError.notAZip
        }

        let nameLength = Int(try archive.littleEndian(at: localOffset + 26, as: UInt16.self))
        let extraLength = Int(try archive.littleEndian(at: localOffset + 28, as: UInt16.self))
        let payloadStart = localOffset + 30 + nameLength + extraLength

        guard payloadStart + compressedSize <= archive.count else { throw ZipError.truncated }
        let payload = archive.subdata(in: payloadStart..<(payloadStart + compressedSize))

        switch method {
        case storeMethod:
            return payload
        case deflateMethod:
            return try inflate(payload, expectedSize: uncompressedSize)
        default:
            throw ZipError.unsupported("压缩方式 \(method)")
        }
    }

    // MARK: - 压缩 / 解压

    /// 用 raw deflate 解压。`expectedSize` 来自 central directory，可以精确分配。
    private static func inflate(_ data: Data, expectedSize: Int) throws -> Data {
        guard expectedSize > 0 else { return Data() }
        guard !data.isEmpty else { throw ZipError.truncated }

        var output = Data(count: expectedSize)
        let written = output.withUnsafeMutableBytes { destination -> Int in
            guard let base = destination.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return data.withUnsafeBytes { source -> Int in
                guard let input = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(
                    base, expectedSize, input, data.count, nil, COMPRESSION_ZLIB
                )
            }
        }

        // 解压长度必须与目录里声明的一致，否则说明数据损坏。
        guard written == expectedSize else { throw ZipError.truncated }
        return output
    }

    /// raw deflate 压缩。返回 nil 表示压缩后反而更大，调用方应改用 store。
    private static func deflate(_ data: Data) -> Data? {
        guard !data.isEmpty else { return Data() }

        // deflate 最坏情况略大于原数据，留一倍余量最省心。
        let capacity = max(64, data.count * 2)
        var output = Data(count: capacity)

        let written = output.withUnsafeMutableBytes { destination -> Int in
            guard let base = destination.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return data.withUnsafeBytes { source -> Int in
                guard let input = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_encode_buffer(
                    base, capacity, input, data.count, nil, COMPRESSION_ZLIB
                )
            }
        }

        guard written > 0, written < data.count else { return nil }
        output.removeSubrange(written..<output.count)
        return output
    }

    // MARK: - 写

    /// 拼一个 zip 包。文本 XML 会被 deflate，压不动的小文件直接用 store。
    static func build(_ entries: [(name: String, data: Data)]) -> Data {
        var output = Data()
        var directory = Data()

        let (dosTime, dosDate) = currentDOSDateTime()

        for entry in entries {
            let nameBytes = Array(entry.name.utf8)
            let crc = crc32(entry.data)

            // 小文件压缩收益低，store 更省 CPU，也不会因 2 字节头反而变大。
            let compressed = entry.data.count >= 256 ? deflate(entry.data) : nil
            let method = compressed == nil ? storeMethod : deflateMethod
            let payload = compressed ?? entry.data
            let localOffset = UInt32(output.count)

            output.appendLE(localSignature)
            output.appendLE(UInt16(20))          // version needed
            output.appendLE(UInt16(0))           // flags
            output.appendLE(method)
            output.appendLE(dosTime)
            output.appendLE(dosDate)
            output.appendLE(crc)
            output.appendLE(UInt32(payload.count))
            output.appendLE(UInt32(entry.data.count))
            output.appendLE(UInt16(nameBytes.count))
            output.appendLE(UInt16(0))           // extra length
            output.append(contentsOf: nameBytes)
            output.append(payload)

            directory.appendLE(centralSignature)
            directory.appendLE(UInt16(20))       // version made by
            directory.appendLE(UInt16(20))       // version needed
            directory.appendLE(UInt16(0))        // flags
            directory.appendLE(method)
            directory.appendLE(dosTime)
            directory.appendLE(dosDate)
            directory.appendLE(crc)
            directory.appendLE(UInt32(payload.count))
            directory.appendLE(UInt32(entry.data.count))
            directory.appendLE(UInt16(nameBytes.count))
            directory.appendLE(UInt16(0))        // extra
            directory.appendLE(UInt16(0))        // comment
            directory.appendLE(UInt16(0))        // disk start
            directory.appendLE(UInt16(0))        // internal attrs
            directory.appendLE(UInt32(0))        // external attrs
            directory.appendLE(localOffset)
            directory.append(contentsOf: nameBytes)
        }

        let directoryOffset = UInt32(output.count)
        output.append(directory)

        output.appendLE(eocdSignature)
        output.appendLE(UInt16(0))               // disk
        output.appendLE(UInt16(0))               // central directory disk
        output.appendLE(UInt16(entries.count))
        output.appendLE(UInt16(entries.count))
        output.appendLE(UInt32(directory.count))
        output.appendLE(directoryOffset)
        output.appendLE(UInt16(0))               // comment length

        return output
    }

    private static func currentDOSDateTime() -> (UInt16, UInt16) {
        let calendar = Calendar(identifier: .gregorian)
        let parts = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: Date()
        )
        let year = max(1980, parts.year ?? 2020)
        let month = parts.month ?? 1
        let day = parts.day ?? 1
        let hour = parts.hour ?? 0
        let minute = parts.minute ?? 0
        let second = (parts.second ?? 0) / 2

        let time = UInt16((hour << 11) | (minute << 5) | second)
        let date = UInt16(((year - 1980) << 9) | (month << 5) | day)
        return (time, date)
    }

    // MARK: - CRC32

    /// 标准 CRC-32（多项式 0xEDB88320），zip 每条记录都要带。
    private static let crcTable: [UInt32] = {
        (0..<256).map { index -> UInt32 in
            var value = UInt32(index)
            for _ in 0..<8 {
                value = (value & 1) == 1 ? (0xEDB8_8320 ^ (value >> 1)) : (value >> 1)
            }
            return value
        }
    }()

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}

// MARK: - Data 小工具

extension Data {
    /// 从指定偏移读一个定宽整数。越界抛错而不是返回垃圾值。
    func littleEndian<T: FixedWidthInteger>(at offset: Int, as type: T.Type) throws -> T {
        let size = MemoryLayout<T>.size
        guard offset >= 0, offset + size <= count else { throw ZipError.truncated }
        var value: T = 0
        for index in 0..<size {
            value |= T(self[offset + index]) << (8 * index)
        }
        return value
    }

    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        let size = MemoryLayout<T>.size
        for index in 0..<size {
            append(UInt8((value >> (8 * index)) & 0xFF))
        }
    }
}
