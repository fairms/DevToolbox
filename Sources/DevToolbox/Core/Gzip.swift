import Foundation
import zlib

/// GZIP（RFC 1952）压缩 / 解压。
///
/// 压缩/解压用系统 zlib 的 raw deflate（windowBits = -15），gzip 头尾按规范
/// 自己拼/拆：10 字节固定头 + 可选 FEXTRA/FNAME/FCOMMENT/FHCRC + deflate
/// 流 + CRC32/ISIZE 尾。这样既支持 FNAME 等头信息、又能精确知道 deflate
/// 流在哪里结束（zlib 的 `total_in`），多成员串联（`cat a.gz b.gz`）也能
/// 逐个拆开校验。
enum GzipError: Error, CustomStringConvertible {
    case emptyInput
    case notGzip
    case truncated
    case unsupportedMethod(UInt8)
    case unsupportedFlags(UInt8)
    case checksumMismatch(expected: UInt32, actual: UInt32)
    case sizeMismatch(expected: UInt32, actual: UInt32)
    case corrupted(String)
    case tooLarge(Int)

    var description: String {
        switch self {
        case .emptyInput:
            return "输入为空"
        case .notGzip:
            return "不是有效的 GZIP 数据（缺少 1F 8B 魔数）"
        case .truncated:
            return "GZIP 数据不完整，可能被截断"
        case .unsupportedMethod(let method):
            return "不支持的压缩方法：\(method)（只支持 deflate）"
        case .unsupportedFlags(let flags):
            return "GZIP 头标志非法：0x\(String(flags, radix: 16))"
        case .checksumMismatch(let expected, let actual):
            return String(
                format: "CRC32 校验失败（文件记录 %08X，实际 %08X）", expected, actual
            )
        case .sizeMismatch(let expected, let actual):
            return "长度校验失败（文件记录 \(expected) 字节，实际 \(actual) 字节）"
        case .corrupted(let reason):
            return "GZIP 数据损坏：\(reason)"
        case .tooLarge(let limit):
            return "解压结果超过上限（\(limit / 1024 / 1024) MB），已中止"
        }
    }
}

struct GzipHeader: Equatable {
    var mtime: Date?
    var fileName: String?
    var comment: String?
    var os: UInt8
    var headerSize: Int
}

enum Gzip {
    /// 解压结果上限，防止压缩炸弹把内存吃光。
    static let maxOutputBytes = 512 * 1024 * 1024

    // MARK: - 压缩

    /// 生成单成员 GZIP：固定 10 字节头（mtime=0，便于复现）+ raw deflate + CRC32/ISIZE。
    static func compress(_ data: Data, fileName: String? = nil) -> Data {
        var output = Data()
        output.append(contentsOf: [0x1F, 0x8B, 0x08, 0x00])
        output.append(contentsOf: [0, 0, 0, 0]) // MTIME = 0
        output.append(0x00)                     // XFL
        output.append(0xFF)                     // OS = unknown

        let nameBytes = fileName.map { Array($0.utf8) }
        if let nameBytes, !nameBytes.isEmpty {
            output[3] |= 0x08 // FNAME
            output.append(contentsOf: nameBytes)
            output.append(0)
        }

        output.append(rawDeflate(data))
        output.appendLE(ZipArchive.crc32(data))
        output.appendLE(UInt32(truncatingIfNeeded: data.count))
        return output
    }

    // MARK: - 解压

    /// 解压，支持多成员串联（`cat a.gz b.gz`），会跳过成员之间允许的 0 填充。
    static func decompress(_ data: Data) throws -> Data {
        guard !data.isEmpty else { throw GzipError.emptyInput }
        var output = Data()
        var offset = 0
        var members = 0

        while offset < data.count {
            if members > 0 {
                // RFC 1952 允许尾部零填充。
                while offset < data.count && data[offset] == 0 { offset += 1 }
                if offset >= data.count { break }
            }
            let result = try decompressMember(data, from: offset, limit: maxOutputBytes - output.count)
            output.append(result.data)
            offset = result.nextOffset
            members += 1
        }

        guard members > 0 else { throw GzipError.notGzip }
        return output
    }

    /// 只解析第一个成员的头，不解压（界面展示用）。
    static func firstHeader(_ data: Data) throws -> GzipHeader {
        guard !data.isEmpty else { throw GzipError.emptyInput }
        var offset = 0
        return try parseHeader(data, at: &offset)
    }

    /// 只读头信息并验证各成员完整性（用于展示压缩文件元信息）。
    static func inspect(_ data: Data) throws -> GzipHeader {
        guard !data.isEmpty else { throw GzipError.emptyInput }
        var offset = 0
        var last: GzipHeader?
        var members = 0
        while offset < data.count {
            if members > 0 {
                while offset < data.count && data[offset] == 0 { offset += 1 }
                if offset >= data.count { break }
            }
            let result = try decompressMember(data, from: offset, limit: maxOutputBytes)
            offset = result.nextOffset
            last = result.header
            members += 1
        }
        guard let last else { throw GzipError.notGzip }
        return last
    }

    private struct MemberResult {
        let data: Data
        let header: GzipHeader
        let nextOffset: Int
    }

    private static func decompressMember(_ data: Data, from start: Int, limit: Int) throws -> MemberResult {
        var offset = start
        let header = try parseHeader(data, at: &offset)
        let inflated = try inflateRaw(data, from: offset, limit: limit)

        // 尾部 8 字节：CRC32 + ISIZE。
        let trailer = inflated.nextOffset
        guard trailer + 8 <= data.count else { throw GzipError.truncated }
        let expectedCRC = try data.littleEndian(at: trailer, as: UInt32.self)
        let expectedSize = try data.littleEndian(at: trailer + 4, as: UInt32.self)

        let actualCRC = ZipArchive.crc32(inflated.data)
        guard actualCRC == expectedCRC else {
            throw GzipError.checksumMismatch(expected: expectedCRC, actual: actualCRC)
        }
        let actualSize = UInt32(truncatingIfNeeded: inflated.data.count)
        guard actualSize == expectedSize else {
            throw GzipError.sizeMismatch(expected: expectedSize, actual: actualSize)
        }
        return MemberResult(data: inflated.data, header: header, nextOffset: trailer + 8)
    }

    /// 解析 GZIP 头，返回头信息并把 `offset` 推到 deflate 数据起点。
    private static func parseHeader(_ data: Data, at offset: inout Int) throws -> GzipHeader {
        let memberStart = offset
        guard offset + 10 <= data.count else { throw GzipError.truncated }
        let id1 = data[offset]
        let id2 = data[offset + 1]
        guard id1 == 0x1F, id2 == 0x8B else { throw GzipError.notGzip }
        let method = data[offset + 2]
        guard method == 8 else { throw GzipError.unsupportedMethod(method) }
        let flags = data[offset + 3]
        // 保留位（5-7）必须为 0。
        guard flags & 0xE0 == 0 else { throw GzipError.unsupportedFlags(flags) }

        let mtimeRaw = try data.littleEndian(at: offset + 4, as: UInt32.self)
        let os = data[offset + 9]
        var cursor = offset + 10

        if flags & 0x04 != 0 { // FEXTRA
            guard cursor + 2 <= data.count else { throw GzipError.truncated }
            let xlen = Int(try data.littleEndian(at: cursor, as: UInt16.self))
            cursor += 2
            guard cursor + xlen <= data.count else { throw GzipError.truncated }
            cursor += xlen
        }

        var fileName: String?
        if flags & 0x08 != 0 { // FNAME
            let start = cursor
            while cursor < data.count && data[cursor] != 0 { cursor += 1 }
            guard cursor < data.count else { throw GzipError.truncated }
            fileName = String(decoding: data[start..<cursor], as: UTF8.self)
            cursor += 1
        }

        var comment: String?
        if flags & 0x10 != 0 { // FCOMMENT
            let start = cursor
            while cursor < data.count && data[cursor] != 0 { cursor += 1 }
            guard cursor < data.count else { throw GzipError.truncated }
            comment = String(decoding: data[start..<cursor], as: UTF8.self)
            cursor += 1
        }

        if flags & 0x02 != 0 { // FHCRC
            guard cursor + 2 <= data.count else { throw GzipError.truncated }
            cursor += 2
        }

        offset = cursor
        return GzipHeader(
            mtime: mtimeRaw == 0 ? nil : Date(timeIntervalSince1970: TimeInterval(mtimeRaw)),
            fileName: fileName,
            comment: comment,
            os: os,
            headerSize: cursor - memberStart
        )
    }

    /// 解压从 `start` 开始的 raw deflate 流。`nextOffset` 指向流结束后的字节
    /// （即 gzip 的 8 字节尾）。`limit` 为剩余可输出字节数。
    private static func inflateRaw(_ data: Data, from start: Int, limit: Int) throws -> (data: Data, nextOffset: Int) {
        guard start < data.count else { throw GzipError.truncated }

        var stream = z_stream()
        let initResult = inflateInit2_(&stream, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard initResult == Z_OK else { throw GzipError.corrupted("无法初始化解压器") }
        defer { inflateEnd(&stream) }

        let remaining = data.count - start
        let chunk = 64 * 1024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { buffer.deallocate() }

        var output = Data()
        var status: Int32 = Z_OK
        var consumed = 0

        try data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { throw GzipError.truncated }
            stream.next_in = UnsafeMutablePointer(mutating: base + start)
            stream.avail_in = uInt(remaining)

            repeat {
                stream.next_out = buffer
                stream.avail_out = uInt(chunk)
                let beforeIn = stream.avail_in
                status = inflate(&stream, Z_NO_FLUSH)
                let produced = chunk - Int(stream.avail_out)
                if produced > 0 {
                    if output.count + produced > limit {
                        throw GzipError.tooLarge(maxOutputBytes)
                    }
                    output.append(buffer, count: produced)
                }
                if status == Z_OK && stream.avail_in == beforeIn && produced == 0 {
                    throw GzipError.truncated
                }
            } while status == Z_OK
            consumed = Int(stream.total_in)
        }

        if status == Z_STREAM_END {
            return (output, start + consumed)
        }
        if status == Z_DATA_ERROR || status == Z_NEED_DICT || status == Z_MEM_ERROR || status == Z_STREAM_ERROR {
            throw GzipError.corrupted("deflate 数据损坏或校验失败")
        }
        throw GzipError.truncated
    }

    /// raw deflate（windowBits = -15）。
    private static func rawDeflate(_ data: Data) -> Data {
        var stream = z_stream()
        let initResult = deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            -15,
            8,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initResult == Z_OK else { return Data() }
        defer { deflateEnd(&stream) }

        let capacity = max(64, Int(compressBound(uLong(data.count))) + 32)
        var output = Data(count: capacity)
        var written = 0

        var dummy: UInt8 = 0
        withUnsafePointer(to: &dummy) { dummyPtr in
            data.withUnsafeBytes { raw in
                let base = raw.bindMemory(to: UInt8.self).baseAddress ?? dummyPtr
                stream.next_in = UnsafeMutablePointer(mutating: base)
                stream.avail_in = uInt(data.count)
                output.withUnsafeMutableBytes { outRaw in
                    guard let outBase = outRaw.bindMemory(to: UInt8.self).baseAddress else { return }
                    stream.next_out = outBase
                    stream.avail_out = uInt(capacity)
                    let status = deflate(&stream, Z_FINISH)
                    if status == Z_STREAM_END {
                        written = Int(stream.total_out)
                    }
                }
            }
        }

        guard written > 0 else { return Data() }
        output.removeSubrange(written..<output.count)
        return output
    }
}
