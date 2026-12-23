import Foundation

/// 标准 Twitter / Hutool 雪花 ID 的位布局。
///
/// 63 位有效（最高位恒 0，保证落在正数区间）：
///
/// ```
/// 0 | 41 位毫秒时间戳 | 5 位数据中心 | 5 位机器号 | 12 位序列号
/// ```
///
/// 默认纪元取 Hutool / Twitter 的 `1288834974657`（2010-11-04 09:42:54.657 UTC）。
/// **解析别人的 ID 必须用同一纪元**，否则时间会整体偏移十几年。
enum SnowflakeLayout {
    static let workerIdBits = 5
    static let datacenterIdBits = 5
    static let sequenceBits = 12

    static let workerIdShift = sequenceBits
    static let datacenterIdShift = sequenceBits + workerIdBits
    static let timestampShift = sequenceBits + workerIdBits + datacenterIdBits

    static let maxWorkerId = (1 << workerIdBits) - 1
    static let maxDatacenterId = (1 << datacenterIdBits) - 1
    static let sequenceMask = (1 << sequenceBits) - 1

    /// 41 位能表示的最大相对毫秒数，约 69.7 年。
    static let maxRelativeMs: Int64 = (1 << 41) - 1

    static let hutoolEpoch: Int64 = 1_288_834_974_657
    static let unixEpoch: Int64 = 0
}

/// 发号器配置。位数固定，只有纪元与两个 ID 可变。
struct SnowflakeConfig: Equatable, Hashable {
    var epoch: Int64
    var workerId: Int
    var datacenterId: Int

    init(
        epoch: Int64 = SnowflakeLayout.hutoolEpoch,
        workerId: Int = 0,
        datacenterId: Int = 0
    ) {
        self.epoch = epoch
        self.workerId = workerId
        self.datacenterId = datacenterId
    }

    var isValid: Bool {
        (0...SnowflakeLayout.maxWorkerId).contains(workerId)
            && (0...SnowflakeLayout.maxDatacenterId).contains(datacenterId)
    }
}

/// 解码结果。同时保留绝对毫秒和相对纪元的毫秒，展示时不必再减。
struct SnowflakeParts: Equatable {
    /// 绝对 Unix 毫秒（相对值已加回纪元）。
    let timestampMs: Int64
    /// 真正写进 41 位里的相对毫秒。
    let relativeMs: Int64
    let datacenterId: Int
    let workerId: Int
    let sequence: Int
    let epoch: Int64

    var date: Date { Date(timeIntervalSince1970: Double(timestampMs) / 1000) }
}

/// 从已有 ID 续写的结果。
struct SnowflakeContinuation: Equatable {
    let baseId: Int64
    let base: SnowflakeParts
    let ids: [Int64]
    /// 实际使用的起点毫秒（当前时间与原 ID 下一毫秒中的较大者）。
    let startTimestampMs: Int64
    /// 最后一个 ID 所在毫秒，便于界面展示时间跨度。
    let endTimestampMs: Int64
    /// 原 ID 那一毫秒里被跳过的序列号个数（seq+1 … 4095）。
    let skippedSequences: Int
}

enum Snowflake {
    /// 从绝对毫秒编码。时间早于纪元、超出 41 位或号段越界都返回 nil。
    static func encode(
        timestampMs: Int64,
        datacenterId: Int,
        workerId: Int,
        sequence: Int,
        config: SnowflakeConfig
    ) -> Int64? {
        let relative = timestampMs - config.epoch
        guard relative >= 0, relative <= SnowflakeLayout.maxRelativeMs else { return nil }
        guard (0...SnowflakeLayout.maxDatacenterId).contains(datacenterId) else { return nil }
        guard (0...SnowflakeLayout.maxWorkerId).contains(workerId) else { return nil }
        guard (0...SnowflakeLayout.sequenceMask).contains(sequence) else { return nil }

        let value = (UInt64(relative) << UInt64(SnowflakeLayout.timestampShift))
            | (UInt64(datacenterId) << UInt64(SnowflakeLayout.datacenterIdShift))
            | (UInt64(workerId) << UInt64(SnowflakeLayout.workerIdShift))
            | UInt64(sequence)

        guard value <= UInt64(Int64.max) else { return nil }
        return Int64(value)
    }

    /// 按解码结果重新编码。号段与时间保持原值。
    static func encode(parts: SnowflakeParts) -> Int64? {
        encode(
            timestampMs: parts.timestampMs,
            datacenterId: parts.datacenterId,
            workerId: parts.workerId,
            sequence: parts.sequence,
            config: SnowflakeConfig(epoch: parts.epoch)
        )
    }

    /// 拆位。负数非法；0 合法（纪元时刻、全零号段）。
    static func decode(_ id: Int64, config: SnowflakeConfig) -> SnowflakeParts? {
        guard id >= 0 else { return nil }
        let value = UInt64(id)
        let relative = Int64(value >> UInt64(SnowflakeLayout.timestampShift))
        return SnowflakeParts(
            timestampMs: relative + config.epoch,
            relativeMs: relative,
            datacenterId: Int((value >> UInt64(SnowflakeLayout.datacenterIdShift)) & UInt64(SnowflakeLayout.maxDatacenterId)),
            workerId: Int((value >> UInt64(SnowflakeLayout.workerIdShift)) & UInt64(SnowflakeLayout.maxWorkerId)),
            sequence: Int(value & UInt64(SnowflakeLayout.sequenceMask)),
            epoch: config.epoch
        )
    }

    /// 批量生成。从 `startTimestampMs`（默认当前毫秒）起、序列 0 开始，
    /// 每毫秒用满 4096 个就进位到下一毫秒。
    ///
    /// 没有用有状态发号器，是因为工具页每次生成都希望从当前时刻重新开始；
    /// 逻辑时间推进与真实发号器的输出分布一致，又不必在快速循环里等真实时钟。
    static func generate(
        config: SnowflakeConfig,
        count: Int,
        startTimestampMs: Int64? = nil
    ) -> [Int64] {
        guard count > 0, config.isValid else { return [] }
        let start = startTimestampMs ?? Int64(Date().timeIntervalSince1970 * 1000)

        var ids: [Int64] = []
        ids.reserveCapacity(count)
        var timestamp = start
        var sequence = 0

        for _ in 0..<count {
            guard let id = encode(
                timestampMs: timestamp,
                datacenterId: config.datacenterId,
                workerId: config.workerId,
                sequence: sequence,
                config: config
            ) else { return ids }

            ids.append(id)
            sequence += 1
            if sequence > SnowflakeLayout.sequenceMask {
                sequence = 0
                timestamp += 1
            }
        }
        return ids
    }

    /// 在已有 ID 基础上续写。
    ///
    /// 起点规则：取 **当前时间** 与原 ID 下一毫秒中的较大者，保证新 ID 既符合
    /// “从现在开始发号”的真实语义，又一定严格大于 base（base 位于未来时不会
    /// 回退）。机器号与数据中心沿用 base 的值。
    ///
    /// - Parameter startTimestampMs: 显式指定起点毫秒；nil 时取当前时间。
    ///   仅用于自测与截图种子，正常调用不传。
    /// - Parameter randomGapMs: 非空时启用随机间隔——每发一个 ID，时间戳就在
    ///   该范围内随机前进若干毫秒，序列归零。这样相邻 ID 不再连号，取值分布
    ///   更接近真实分散写入。传 `1...1` 等价于每毫秒一个；传 nil 则保持
    ///   “同毫秒序列递增、溢出进位”的连续发号。
    static func continueAfter(
        _ baseId: Int64,
        count: Int,
        config: SnowflakeConfig,
        startTimestampMs: Int64? = nil,
        randomGapMs: ClosedRange<Int>? = nil
    ) -> SnowflakeContinuation? {
        guard count > 0, let base = decode(baseId, config: config) else { return nil }

        let skipped = max(0, SnowflakeLayout.sequenceMask - base.sequence)
        let now = startTimestampMs ?? Int64(Date().timeIntervalSince1970 * 1000)
        let start = max(now, base.timestampMs + 1)

        var ids: [Int64] = []
        ids.reserveCapacity(count)
        var timestamp = start
        var sequence = 0
        var lastTimestamp = start

        for _ in 0..<count {
            guard let id = encode(
                timestampMs: timestamp,
                datacenterId: base.datacenterId,
                workerId: base.workerId,
                sequence: sequence,
                config: config
            ) else { return nil }

            ids.append(id)
            lastTimestamp = timestamp

            if let gap = randomGapMs {
                // 随机间隔：直接跳到下一个时间戳，序列用 0。
                // 下限强制至少 1ms，否则可能落在同一毫秒产生重复值。
                let lower = max(1, gap.lowerBound)
                let upper = max(lower, gap.upperBound)
                timestamp += Int64(Int.random(in: lower...upper))
                sequence = 0
            } else {
                sequence += 1
                if sequence > SnowflakeLayout.sequenceMask {
                    sequence = 0
                    timestamp += 1
                }
            }
        }

        return SnowflakeContinuation(
            baseId: baseId,
            base: base,
            ids: ids,
            startTimestampMs: start,
            endTimestampMs: lastTimestamp,
            skippedSequences: skipped
        )
    }

    /// 宽松解析用户输入：允许前后空白、下划线分组、`0x` 十六进制。
    static func parseID(_ raw: String) -> Int64? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        text.removeAll { $0 == "_" || $0 == " " }
        guard !text.isEmpty else { return nil }

        if text.lowercased().hasPrefix("0x") {
            return Int64(text.dropFirst(2), radix: 16)
        }
        return Int64(text)
    }
}
