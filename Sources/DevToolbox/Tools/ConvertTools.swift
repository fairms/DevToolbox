import SwiftUI

// MARK: - Timestamp

/// Unix 时间戳 ⇄ 人类可读时间。
///
/// 支持四类输入：
/// 1. Unix 时间戳 —— 按位数自动识别秒 / 毫秒 / 微秒 / 纳秒，也可手动指定；
/// 2. `now` —— 直接取当前时间；
/// 3. 常见日期字符串 —— ISO 8601、`yyyy-MM-dd HH:mm:ss`、纯日期；
/// 4. 数学表达式 —— 例如 `1735689600+3600`、`(1735689600/60)*60`。
///
/// 每个结果字段都有独立复制按钮，避免“复制整块再手工挑一行”。
struct TimestampToolView: View {
    private enum Unit: String, CaseIterable {
        case auto = "自动"
        case seconds = "秒"
        case millis = "毫秒"
        case micros = "微秒"
        case nanos = "纳秒"
        case ntp = "NTP"
        case filetime = "FILETIME"

        /// 时间戳纪元与 Unix 纪元之间的秒差。
        static let unixToNTP: Double = 2_208_988_800      // 1900-01-01 → 1970-01-01
        static let unixToFiletime: Int64 = 11_644_473_600 // 1601-01-01 → 1970-01-01

        /// 把时间戳数值换算成 Unix 秒。
        ///
        /// NTP 与 FILETIME 的纪元不同，必须先把偏移扣掉；它们**不能**参与
        /// 「自动」档的位数猜测——NTP 秒和 Unix 秒同量级，猜不出来。
        func seconds(from value: Double, autoMagnitude magnitude: Double) -> Double {
            switch self {
            case .auto:
                let divisor: Double = magnitude > 1e17 ? 1e9
                    : (magnitude > 1e14 ? 1e6 : (magnitude > 1e11 ? 1e3 : 1))
                return value / divisor
            case .seconds: return value
            case .millis: return value / 1e3
            case .micros: return value / 1e6
            case .nanos: return value / 1e9
            case .ntp: return value - Self.unixToNTP
            case .filetime: return value / 10_000_000 - Double(Self.unixToFiletime)
            }
        }
    }

    @State private var input = ""
    @State private var unit: Unit = .auto
    @State private var extraZones: [String] = []
    @State private var pendingZone = ""

    /// 仅用于截图验证：`DEVTOYS_TS_INPUT` 指定初始输入，
    /// `DEVTOYS_TS_DEMO=1` 时填一组默认值。
    ///
    /// 与 diff 页同理，种子放在 `onAppear` 而不是 `init`：SwiftUI 会为同一个
    /// 页面创建多个视图实例，`init` 可能作用在最终没上屏的那一个上。
    /// 静态计数保证整个进程只填一次，顺带能当“切页是否重建”的判据。
    nonisolated(unsafe) private static var demoSeedCount = 0

    private func seedDemoInputIfNeeded() {
        let env = ProcessInfo.processInfo.environment
        guard let seed = env["DEVTOYS_TS_INPUT"] ?? (env["DEVTOYS_TS_DEMO"] == "1" ? "1796702217" : nil) else {
            return
        }
        guard Self.demoSeedCount == 0 else { return }
        Self.demoSeedCount += 1
        guard input.isEmpty else { return }
        input = seed

        // 逗号分隔的时区列表，仅用于截图验证“其他时区”区块。
        if let zones = env["DEVTOYS_TS_ZONES"] {
            extraZones = zones.split(separator: ",").map(String.init)
        }

        // 仅用于截图验证手动单位档位：
        // seconds|millis|micros|nanos|ntp|filetime|auto
        switch env["DEVTOYS_TS_UNIT"] {
        case "seconds": unit = .seconds
        case "millis": unit = .millis
        case "micros": unit = .micros
        case "nanos": unit = .nanos
        case "ntp": unit = .ntp
        case "filetime": unit = .filetime
        case "auto": unit = .auto
        default: break
        }
    }

    // MARK: 日期解析

    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let isoPlainFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static func makeFormatter(_ format: String, zone: TimeZone = .current) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        formatter.timeZone = zone
        return formatter
    }

    /// 供“其他本地格式”这一组使用的英文格式，顺序与 DevUtils 一致。
    private static let localFormats: [(String, String)] = [
        ("完整", "EEEE, MMM d, yyyy"),
        ("短日期", "MM/dd/yyyy"),
        ("ISO 日期", "yyyy-MM-dd"),
        ("日期 + 时间", "MM-dd-yyyy HH:mm"),
        ("12 小时制", "MMM d, h:mm a"),
        ("年月", "MMMM yyyy")
    ]

    private static let zoneOptions: [(id: String, label: String)] = [
        ("UTC", "UTC"),
        ("Asia/Shanghai", "上海"),
        ("Asia/Tokyo", "东京"),
        ("Asia/Singapore", "新加坡"),
        ("Asia/Kolkata", "加尔各答"),
        ("Asia/Dubai", "迪拜"),
        ("Europe/London", "伦敦"),
        ("Europe/Paris", "巴黎"),
        ("Europe/Berlin", "柏林"),
        ("Europe/Moscow", "莫斯科"),
        ("America/New_York", "纽约"),
        ("America/Chicago", "芝加哥"),
        ("America/Denver", "丹佛"),
        ("America/Los_Angeles", "洛杉矶"),
        ("America/Sao_Paulo", "圣保罗"),
        ("Australia/Sydney", "悉尼"),
        ("Pacific/Auckland", "奥克兰")
    ]

    private var trimmedInput: String {
        input.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 表达式里的运算结果，作为时间戳数值再按单位换算。
    private var expressionValue: Double? {
        let text = trimmedInput
        guard !text.isEmpty else { return nil }
        // 只有出现运算符时才走表达式求值，否则纯数字会重复解析。
        // 符号集合必须覆盖归一化后的全角/排版运算符，否则 `1×60`
        // 会被判成“没有运算符”，从而完全不进求值分支。
        guard text.contains(where: { "+-*/()×÷−–".contains($0) }) else { return nil }
        return SimpleMathParser.evaluate(text)
    }

    private var parsedDate: Date? {
        let text = trimmedInput
        guard !text.isEmpty else { return nil }

        if text.lowercased() == "now" { return Date() }

        // `Int64(text)` 解析不了 `134411758170000000.0` 这种带 `.0` 的写法，
        // 但它会落到下面的 Double 分支丢掉末几位。这里手动接受「整数部分 +
        // 全零小数」两种形态。
        //
        // 千万别用 `Decimal(string:)` 做这件事：它只贪婪解析数字前缀，
        // `Decimal(string: "2026-11-01 00:00:00")` 会返回 2026，整数校验
        // 因此通过，日期就被当成 2026 秒的时间戳——这是一次真实的回归。
        let exactIntegerValue: Int64? = {
            if let value = Int64(text) { return value }
            // 形如 `123.000`：小数部分必须全是 0，整数部分仍要严格可解析。
            let parts = text.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 2,
                  !parts[1].isEmpty,
                  parts[1].allSatisfy({ $0 == "0" }),
                  let value = Int64(parts[0]) else { return nil }
            return value
        }()

        // 纯整数优先走 Int64 精确路径。
        //
        // 2026 年的 FILETIME 约 1.34×10¹⁷，而 Double 只能精确表示到
        // 9×10¹⁵ 的整数，用浮点换算会直接丢位——17 位数字最后几位会变。
        if let exact = exactIntegerValue {
            switch unit {
            case .filetime:
                let secondsPart = exact / 10_000_000 - Unit.unixToFiletime
                let remainder = exact % 10_000_000
                return Date(timeIntervalSince1970: Double(secondsPart) + Double(remainder) / 10_000_000)
            case .ntp:
                return Date(timeIntervalSince1970: Double(exact) - Unit.unixToNTP)
            default:
                return Date(timeIntervalSince1970: unit.seconds(from: Double(exact), autoMagnitude: Double(abs(exact))))
            }
        }

        // 带小数点的数字（含负号）按时间戳处理。
        if let value = Double(text) {
            return Date(timeIntervalSince1970: unit.seconds(from: value, autoMagnitude: abs(value)))
        }

        // 日期字符串必须在表达式之前尝试：`2026-12-08` 里的 `-`
        // 会被表达式求值当成减法，解出 2006 这种荒谬结果。
        if let parsed = Self.isoFormatter.date(from: text) { return parsed }
        if let parsed = Self.isoPlainFormatter.date(from: text) { return parsed }
        if let parsed = Self.makeFormatter("yyyy-MM-dd HH:mm:ss").date(from: text) { return parsed }
        if let parsed = Self.makeFormatter("yyyy-MM-dd HH:mm").date(from: text) { return parsed }
        if let parsed = Self.makeFormatter("yyyy-MM-dd").date(from: text) { return parsed }

        guard let value = expressionValue else { return nil }
        return Date(timeIntervalSince1970: unit.seconds(from: value, autoMagnitude: abs(value)))
    }

    private var errorMessage: String? {
        guard !trimmedInput.isEmpty, parsedDate == nil else { return nil }
        return "无法识别：既不是时间戳、可解析的日期，也不是合法表达式"
    }

    // MARK: 结果字段

    private struct Field: Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    private func relativeText(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    private func calendarText(_ date: Date) -> (dayOfYear: Int, weekOfYear: Int, isLeap: Bool) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let day = calendar.ordinality(of: .day, in: .year, for: date) ?? 0
        let week = calendar.component(.weekOfYear, from: date)
        let isLeap = calendar.range(of: .day, in: .year, for: date)?.count == 366
        return (day, week, isLeap)
    }

    private func primaryFields(_ date: Date) -> [Field] {
        let seconds = date.timeIntervalSince1970
        // `Z` 输出 +0800，`ZZZZ` 会输出 GMT+08:00。参考图用的是前者，而且更短。
        // 年份放在时区前面：ctime 那种「...+0800 2026」把年份甩在行尾，读起来别扭。
        let localText = Self.makeFormatter("EEE MMM d, yyyy HH:mm:ss Z").string(from: date)
        let utcText = Self.makeFormatter("yyyy-MM-dd'T'HH:mm:ss'Z'", zone: TimeZone(identifier: "UTC")!).string(from: date)
        let calendar = calendarText(date)

        return [
            Field(label: "本地时间", value: localText),
            Field(label: "UTC (ISO 8601)", value: utcText),
            Field(label: "相对时间", value: relativeText(date)),
            Field(label: "Unix 时间戳（秒）", value: String(Int(seconds.rounded(.down)))),
            Field(label: "Unix 时间戳（毫秒）", value: String(Int((seconds * 1000).rounded(.down)))),
            Field(label: "一年中第几天", value: "\(calendar.dayOfYear)"),
            Field(label: "第几周", value: "\(calendar.weekOfYear)"),
            Field(label: "是否闰年", value: calendar.isLeap ? "true" : "false")
        ]
    }

    /// NTP 时间戳：纪元 1900-01-01，标准表示是 32.32 定点数
    /// （高 32 位整秒、低 32 位小数），所以除了十进制还给出 8 字节十六进制。
    private static func ntpFields(_ date: Date) -> [Field] {
        let seconds = date.timeIntervalSince1970 + Unit.unixToNTP
        let whole = floor(seconds)
        let fraction = seconds - whole

        // 2036-02-07 之后高 32 位会溢出（NTP era 翻转）。用
        // truncatingIfNeeded 规避崩溃；展示时仍按当前 era 的字面值。
        let high = UInt32(truncatingIfNeeded: UInt64(max(whole, 0)))
        // fraction ∈ [0,1)，乘 2³² 后最大正好到 2³²（会进位成整秒），
        // 先转 UInt64 再截断成 UInt32 才不会崩。
        let low = UInt32(truncatingIfNeeded: UInt64((fraction * 4_294_967_296).rounded()))

        // 整秒输入时（fraction == 0）不显示 `.000000`，避免一行全是尾巴零；
        // 有小数才展开到微秒，NTP 的小数部分本来就是有效信息。
        let decimal: String
        if fraction > 0.0000005 {
            decimal = String(format: "%.6f", seconds)
        } else {
            decimal = String(format: "%.0f", seconds)
        }
        let hex = String(format: "0x%08X%08X", high, low)
        return [
            Field(label: "NTP 时间戳", value: decimal),
            Field(label: "NTP（十六进制）", value: hex)
        ]
    }

    /// Windows FILETIME：纪元 1601-01-01 UTC，单位 100 纳秒。
    ///
    /// 拆分整数秒与小数部分再分别换算，避免 `unix * 1e7` 在 Double 里
    /// 丢精度——1.34×10¹⁷ 已经远超 Double 能精确表示的整数范围。
    private static func filetimeFields(_ date: Date) -> [Field] {
        let unix = date.timeIntervalSince1970
        let whole = Int64(floor(unix))
        let fraction = Int64(((unix - Double(whole)) * 10_000_000).rounded())
        let filetime = (whole + Unit.unixToFiletime) * 10_000_000 + fraction

        return [
            Field(label: "Windows FILETIME", value: String(filetime)),
            Field(label: "FILETIME（十六进制）", value: String(format: "0x%016llX", UInt64(bitPattern: filetime)))
        ]
    }

    private func otherFormatFields(_ date: Date) -> [Field] {
        Self.localFormats.map { item in
            Field(label: item.0, value: Self.makeFormatter(item.1).string(from: date))
        }
    }

    /// 把时区偏移格式化成 `+08:00` / `-05:00`。
    ///
    /// 不能直接用 `XXX`：它在偏移为零时输出单字母 `Z`，和相邻的
    /// `-05:00` 并排看很突兀，也不方便肉眼比对。
    private static func offsetText(for zone: TimeZone, at date: Date) -> String {
        let totalMinutes = zone.secondsFromGMT(for: date) / 60
        let sign = totalMinutes < 0 ? "-" : "+"
        let magnitude = abs(totalMinutes)
        return String(format: "%@%02d:%02d", sign, magnitude / 60, magnitude % 60)
    }

    private func zoneText(_ date: Date, zoneID: String) -> String {
        let zone = TimeZone(identifier: zoneID) ?? .current
        let stamp = Self.makeFormatter("yyyy-MM-dd HH:mm:ss", zone: zone).string(from: date)
        return "\(stamp) (\(Self.offsetText(for: zone, at: date)))"
    }

    private func zoneLabel(_ zoneID: String) -> String {
        if zoneID == TimeZone.current.identifier { return "本地" }
        return Self.zoneOptions.first { $0.id == zoneID }?.label ?? zoneID
    }

    private var availableZones: [(id: String, label: String)] {
        let used = Set(extraZones + [TimeZone.current.identifier])
        return Self.zoneOptions.filter { !used.contains($0.id) }
    }

    // MARK: 视图

    private func labeledField(_ field: Field, onRemove: (() -> Void)? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(field.label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                if let onRemove {
                    // 移除按钮必须紧贴自己的标签，不能甩到右边——
                    // 两列网格里它会贴着下一个时区的标签，被误认成那一条的按钮。
                    PaneButton(symbol: "xmark.circle.fill", help: "移除该时区", action: onRemove)
                }

                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                Text(field.value)
                    .font(.system(size: 12, design: .monospaced))
                    // 这里刻意不开 textSelection：只读的展示值一旦开了，
                    // 整行会变成 I-beam 光标，看起来像输入框。复制交给右侧按钮。
                    .help(field.value)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Theme.hairline, lineWidth: 1)
                    )

                CopyButton(value: field.value, help: "复制\(field.label)")
            }
        }
    }

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("例如 1796702217、2026-12-08 11:56:57、now 或 1796702217+3600", text: $input)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13, design: .monospaced))

                Button("现在") {
                    input = String(Int(Date().timeIntervalSince1970))
                }
                ActionButton(symbol: "doc.on.clipboard", title: "粘贴", help: "从剪贴板粘贴") {
                    if let value = NSPasteboard.general.string(forType: .string) {
                        input = value
                    }
                }
                ActionButton(symbol: "xmark", title: "清空") { input = "" }
            }

            Text("提示：支持 + − × ÷ 与括号，例如 1735689600+86400")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
        .padding(10)
        .background(Theme.paneBase, in: RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
    }

    private func resultsSection(_ date: Date) -> some View {
        let fields = primaryFields(date)
        // 4/4 分成两列：参考图是左列放时间表示、右列放历法信息，
        // 但那样右侧会比左侧少一行，底部留一块空。这里左右各 4 条，
        // 视觉上更整齐。
        let left = Array(fields.prefix(4))
        let right = Array(fields.dropFirst(4))

        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(left) { labeledField($0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 12) {
                    ForEach(right) { labeledField($0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // NTP / FILETIME 单独一组，避免和 Unix 那 8 条挤在一起。
            // 这两者纪元不同（1900 / 1601），放在一起才不容易看混。
            VStack(alignment: .leading, spacing: 10) {
                Text("其他系统时间戳")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 20), GridItem(.flexible(), spacing: 20)],
                    alignment: .leading,
                    spacing: 10
                ) {
                    ForEach(Self.ntpFields(date) + Self.filetimeFields(date)) { labeledField($0) }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("其他本地格式")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 20), GridItem(.flexible(), spacing: 20)],
                    alignment: .leading,
                    spacing: 10
                ) {
                    ForEach(otherFormatFields(date)) { labeledField($0) }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("其他时区")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)

                    if !availableZones.isEmpty {
                        Picker("", selection: $pendingZone) {
                            // 不要带「…」：menu 样式的箭头本身占 ~30pt，
                            // 文本再加省略号会被系统二次截断成「添加时区 ...」。
                            Text("选择时区").tag("")
                            ForEach(availableZones, id: \.id) { zone in
                                Text(zone.label).tag(zone.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        // 150 宽会被箭头挤压，190 实测刚好完整显示。
                        .frame(width: 170)

                        Button("添加") {
                            guard !pendingZone.isEmpty else { return }
                            extraZones.append(pendingZone)
                            pendingZone = ""
                        }
                        .disabled(pendingZone.isEmpty)
                    }
                }

                if extraZones.isEmpty {
                    Text("选择一个时区后可在这里查看对应时间")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                } else {
                    LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: 20), GridItem(.flexible(), spacing: 20)],
                        alignment: .leading,
                        spacing: 10
                    ) {
                        ForEach(extraZones, id: \.self) { zoneID in
                            labeledField(
                                Field(label: zoneLabel(zoneID), value: zoneText(date, zoneID: zoneID))
                            ) {
                                extraZones.removeAll { $0 == zoneID }
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.paneBase, in: RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
    }

    private var emptyHint: some View {
        Text(trimmedInput.isEmpty ? "输入时间戳、日期或表达式后显示结果" : "无法解析该输入")
            .font(.system(size: 11.5))
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
            .background(Theme.paneBase, in: RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 1)
            )
    }

    var body: some View {
        ToolScaffold {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    inputCard

                    if let errorMessage {
                        InlineError(message: errorMessage)
                    }

                    if let date = parsedDate {
                        resultsSection(date)
                    } else {
                        emptyHint
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 8)
            }
        } controls: {
            OptionBar {
                Picker("", selection: $unit) {
                    ForEach(Unit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                // 7 档（自动/秒/毫秒/微秒/纳秒/NTP/FILETIME），260 会让
                // 「FILETIME」被截成「FILE...」。380 实测每段都完整。
                .frame(width: 380)

                if let date = parsedDate {
                    StatChip(label: "Unix", value: "\(Int(date.timeIntervalSince1970))")
                }
            }
        }
        .onAppear { seedDemoInputIfNeeded() }
    }
}

/// 只做四则运算和括号的求值器。
///
/// 时间戳换算时经常要手算“再加一天”“换成毫秒”，内建一个最小求值器比
/// 让用户自己开计算器更顺手。故意不支持函数和幂运算——保持实现可审计。
private struct SimpleMathParser {
    private let chars: [Character]
    private var index = 0

    private init(_ text: String) {
        chars = Array(text.filter { !$0.isWhitespace })
    }

    static func evaluate(_ text: String) -> Double? {
        // 把用户从别处粘来的全角/排版符号归一成 ASCII 运算符，
        // 否则"1×60"这类输入会被当成非法字符直接失败。
        let normalized = text
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "–", with: "-")
        var parser = SimpleMathParser(normalized)
        guard let value = parser.parseExpression(), parser.index == parser.chars.count else {
            return nil
        }
        return value
    }

    private func peek() -> Character? {
        index < chars.count ? chars[index] : nil
    }

    private mutating func parseExpression() -> Double? {
        guard var value = parseTerm() else { return nil }
        while let op = peek(), op == "+" || op == "-" {
            index += 1
            guard let rhs = parseTerm() else { return nil }
            value = op == "+" ? value + rhs : value - rhs
        }
        return value
    }

    private mutating func parseTerm() -> Double? {
        guard var value = parseFactor() else { return nil }
        while let op = peek(), op == "*" || op == "/" {
            index += 1
            guard let rhs = parseFactor() else { return nil }
            if op == "*" {
                value *= rhs
            } else {
                guard rhs != 0 else { return nil }
                value /= rhs
            }
        }
        return value
    }

    private mutating func parseFactor() -> Double? {
        if let op = peek(), op == "+" {
            index += 1
            return parseFactor()
        }
        if let op = peek(), op == "-" {
            index += 1
            guard let value = parseFactor() else { return nil }
            return -value
        }
        if let op = peek(), op == "(" {
            index += 1
            guard let value = parseExpression(), peek() == ")" else { return nil }
            index += 1
            return value
        }

        var literal = ""
        while let character = peek(), character.isNumber || character == "." {
            literal.append(character)
            index += 1
        }
        guard !literal.isEmpty else { return nil }
        return Double(literal)
    }
}

// MARK: - Number base

struct NumberBaseToolView: View {
    private enum BitWidth: Int, CaseIterable {
        case b8 = 8
        case b16 = 16
        case b32 = 32
        case b64 = 64
    }

    @State private var input = "255"
    @State private var sourceBase = 10
    @State private var bitWidth: BitWidth = .b8

    /// 仅用于截图验证。种在 `onAppear` 而不是 `init`：SwiftUI 会为同一页面
    /// 创建多个视图实例，`init` 可能作用在最终没上屏的那个上，截图会全空。
    nonisolated(unsafe) private static var demoSeedCount = 0

    private func seedDemoIfNeeded() {
        let env = ProcessInfo.processInfo.environment
        guard env["DEVTOYS_NB_INPUT"] != nil || env["DEVTOYS_NB_WIDTH"] != nil else { return }
        guard Self.demoSeedCount == 0 else { return }
        Self.demoSeedCount += 1

        if let seed = env["DEVTOYS_NB_INPUT"] { input = seed }
        switch env["DEVTOYS_NB_WIDTH"] {
        case "16": bitWidth = .b16
        case "32": bitWidth = .b32
        case "64": bitWidth = .b64
        case "8": bitWidth = .b8
        default: break
        }
    }

    private var value: Int64? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: " ", with: "")
            .lowercased()

        guard !text.isEmpty else { return nil }

        var negative = false
        if text.hasPrefix("-") {
            negative = true
            text.removeFirst()
        } else if text.hasPrefix("+") {
            text.removeFirst()
        }

        var radix = sourceBase
        if text.hasPrefix("0x") {
            radix = 16
            text.removeFirst(2)
        } else if text.hasPrefix("0b") {
            radix = 2
            text.removeFirst(2)
        } else if text.hasPrefix("0o") {
            radix = 8
            text.removeFirst(2)
        }

        guard !text.isEmpty, let magnitude = UInt64(text, radix: radix),
              magnitude <= UInt64(Int64.max) else { return nil }

        let signed = Int64(magnitude)
        return negative ? -signed : signed
    }

    private var errorMessage: String? {
        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        guard value == nil else { return nil }
        return "不是合法的 \(sourceBase) 进制数字"
    }

    /// 有效位必须和上面那行二进制用同一套口径。
    ///
    /// 不能再用 `magnitude` 的二进制长度：`-1` 的 magnitude 是 1，会报
    /// 「1 bit」，但旁边补码二进制明明有 64 个 1，自相矛盾。
    private var effectiveBitCount: Int {
        guard let masked = maskedRaw else { return 0 }
        if masked == 0 { return 1 }
        return 64 - masked.leadingZeroBitCount
    }

    private var rows: [[String]] {
        guard let value else { return [] }
        let magnitude = value.magnitude
        let sign = value < 0 ? "-" : ""

        // 负数在二进制/十六进制栏按**当前位宽补码**显示，和下方位视图
        // 说的是同一件事。否则输入 -1 时这里写 `-1`、位视图却全 1，
        // 两个区块自相矛盾。八进制/十进制补码不常用，仍用负号表示。
        let comp = maskedRaw
        let binaryText = comp.map { String($0, radix: 2) } ?? (sign + String(magnitude, radix: 2))
        let hexText = comp.map { String($0, radix: 16).uppercased() } ?? (sign + String(magnitude, radix: 16).uppercased())

        return [
            ["二进制 (0b)", binaryText],
            ["八进制 (0o)", sign + String(magnitude, radix: 8)],
            ["十进制", "\(value)"],
            ["十六进制 (0x)", hexText],
            ["有效位", "\(effectiveBitCount) bit"]
        ]
    }

    private var bitView: String {
        guard let value else { return "" }
        let width = bitWidth.rawValue
        let raw = UInt64(bitPattern: value)
        let mask: UInt64 = width == 64 ? .max : ((UInt64(1) << UInt64(width)) - 1)
        let binary = String(raw & mask, radix: 2)
        let padded = String(repeating: "0", count: max(0, width - binary.count)) + binary

        var groups: [String] = []
        var index = padded.startIndex
        while index < padded.endIndex {
            let next = padded.index(index, offsetBy: 8, limitedBy: padded.endIndex) ?? padded.endIndex
            groups.append(String(padded[index..<next]))
            index = next
        }
        return groups.joined(separator: " ")
    }

    // MARK: 位视图

    private struct BitGroup: Identifiable {
        /// 字节序号，0 表示最低字节。
        let id: Int
        let lowBit: Int
        let highBit: Int
        /// 组内从高位到低位的 8 个开关。
        let bits: [Bool]
    }

    private var currentWidth: Int { bitWidth.rawValue }

    /// 按当前位宽截断后的原始位模式。负数是补码，所以必须先转无符号再掩码。
    private var maskedRaw: UInt64? {
        guard let value else { return nil }
        let mask: UInt64 = currentWidth == 64 ? .max : ((UInt64(1) << UInt64(currentWidth)) - 1)
        return UInt64(bitPattern: value) & mask
    }

    private var bitGroups: [BitGroup] {
        guard let masked = maskedRaw else { return [] }
        // 高位字节排在前面，和手写二进制一致。
        return (0..<(currentWidth / 8)).reversed().map { byteIndex in
            let bits = stride(from: 7, through: 0, by: -1).map { offset -> Bool in
                (masked >> UInt64(byteIndex * 8 + offset)) & 1 == 1
            }
            return BitGroup(id: byteIndex,
                            lowBit: byteIndex * 8,
                            highBit: byteIndex * 8 + 7,
                            bits: bits)
        }
    }

    /// 写回输入框时沿用原来的前缀，避免点一下位就从 `0x1F` 跳成 `31`。
    private var inputPrefix: String {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("0x") { return "0x" }
        if text.hasPrefix("0b") { return "0b" }
        if text.hasPrefix("0o") { return "0o" }
        return ""
    }

    /// 前缀本身隐含进制，优先于顶部选择的源进制。
    private var effectiveRadix: Int {
        switch inputPrefix {
        case "0x": return 16
        case "0b": return 2
        case "0o": return 8
        default: return sourceBase
        }
    }

    /// 按当前位宽解释位模式并写回输入框。
    ///
    /// 写回时保留原来的进制前缀：点一下位不该让 `0x1F` 变成 `31`。
    /// 符号仍按「最高位为 1 即负数」补码解释。
    private func setBits(_ raw: UInt64) {
        let mask: UInt64 = currentWidth == 64 ? .max : ((UInt64(1) << UInt64(currentWidth)) - 1)
        let masked = raw & mask
        let wasNonNegative = (value ?? 0) >= 0

        // 写回形式跟随「点击前的那次输入」，而不是无脑按有符号解释。
        //
        // 8 bit 下 255 点掉一位，位模式是 11111110。按有符号解释是 -2，
        // 但用户是从 255 这个正数出发的，看到 -2 只会以为算错了。
        //
        // 唯一的例外是 64 位且最高位为 1：解析器只接受 ≤ Int64.max 的
        // 无符号值，写 18446744073709551615 会让输入框直接变成「无法解析」。
        // 那种情况下全 1 就是 -1，用有符号写回反而正确。
        if wasNonNegative && masked <= UInt64(Int64.max) {
            input = inputPrefix + String(masked, radix: effectiveRadix).uppercased()
            return
        }

        let signed: Int64
        if currentWidth == 64 {
            signed = Int64(bitPattern: masked)
        } else {
            let signBit = UInt64(1) << UInt64(currentWidth - 1)
            let extended = (masked & signBit) != 0 ? masked | ~mask : masked
            signed = Int64(bitPattern: extended)
        }

        let sign = signed < 0 ? "-" : ""
        input = sign + inputPrefix + String(signed.magnitude, radix: effectiveRadix).uppercased()
    }

    private func toggleBit(_ bitIndex: Int) {
        guard let masked = maskedRaw else { return }
        setBits(masked ^ (UInt64(1) << UInt64(bitIndex)))
    }

    private struct BitCell: View {
        let isOn: Bool
        let bitIndex: Int
        var scale: CGFloat = 1
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                Text(isOn ? "1" : "0")
                    .font(.system(size: 10.5 * scale, weight: .semibold, design: .monospaced))
                    // 0 位原先是 subtleFill + secondary，浅灰底配灰字几乎读不出
                    // 数字。改用 hoverFill 底 + 更实的前景色，0/1 一眼可分。
                    .foregroundStyle(isOn ? Color.white : Color.primary.opacity(0.62))
                    .frame(width: 17 * scale, height: 19 * scale)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(isOn ? Color.accentColor : Theme.hoverFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(Theme.hairlineStrong, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("第 \(bitIndex) 位（点击翻转）")
        }
    }

    private struct BitOperation {
        let label: String
        let help: String
        let apply: (UInt64) -> UInt64
    }

    private var bitOperations: [BitOperation] {
        [
            BitOperation(label: "取反", help: "按当前位宽全部取反") { ~$0 },
            BitOperation(label: "左移", help: "左移一位") { $0 << 1 },
            BitOperation(label: "右移", help: "右移一位（无符号）") { $0 >> 1 },
            BitOperation(label: "清空", help: "所有位置 0") { _ in 0 }
        ]
    }

    /// 字节组少时（8/16 bit）空间很富余，把格子放大才不至于缩在左上角。
    private var cellScale: CGFloat {
        switch bitGroups.count {
        case 0...1: return 1.6
        case 2: return 1.35
        default: return 1
        }
    }

    private var bitGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 8/16 bit 只有 1–2 个字节组，硬排两列会让内容全挤在左半边；
            // 组数少时单列横排，占满宽度更匀称。
            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: 18, alignment: .leading),
                    count: bitGroups.count > 2 ? 2 : 1
                ),
                alignment: .leading,
                spacing: 10
            ) {
                ForEach(bitGroups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("bit \(group.highBit)–\(group.lowBit)")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 2 * cellScale) {
                            ForEach(Array(group.bits.enumerated()), id: \.offset) { offset, on in
                                BitCell(
                                    isOn: on,
                                    bitIndex: group.highBit - offset,
                                    scale: cellScale
                                ) {
                                    toggleBit(group.highBit - offset)
                                }
                            }
                        }
                    }
                }
            }

            Rectangle()
                .fill(Theme.hairline)
                .frame(height: 1)

            HStack(spacing: 8) {
                if let masked = maskedRaw {
                    StatChip(label: "置位", value: "\(masked.nonzeroBitCount)")
                    StatChip(label: "无符号", value: "\(masked)")
                    StatChip(label: "有符号", value: "\(value ?? 0)")

                    Spacer(minLength: 8)

                    // 整体位移 / 取反 / 清空，逐位点太慢时的快捷出口。
                    ForEach(bitOperations, id: \.label) { op in
                        Button(op.label) { setBits(op.apply(masked)) }
                            .buttonStyle(.borderless)
                            .font(.system(size: 10.5))
                            .help(op.help)
                    }
                } else {
                    Text("输入数值后显示")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }

            // 字节序放在位视图底部：它说的是同一份位模式的不同存储顺序，
            // 紧挨着看才容易对照，也顺手填掉了原来的空白。
            if !byteRows.isEmpty {
                HStack(spacing: 16) {
                    Text("字节序")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.tertiary)

                    ForEach(byteRows, id: \.label) { row in
                        HStack(spacing: 5) {
                            Text(row.label)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.tertiary)
                            Text(row.value)
                                .font(.system(size: 10.5, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            CopyButton(value: row.value, help: "复制\(row.label)字节序列")
                        }
                    }

                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: 字节序

    private var byteRows: [(label: String, value: String)] {
        guard let masked = maskedRaw else { return [] }
        let count = currentWidth / 8
        let bytes = (0..<count).map { offset in
            UInt8(truncatingIfNeeded: masked >> UInt64(offset * 8))
        }
        let hex: ([UInt8]) -> String = { list in
            list.map { String(format: "%02X", Int($0)) }.joined(separator: " ")
        }
        return [
            ("大端 (BE)", hex(bytes.reversed())),
            ("小端 (LE)", hex(bytes))
        ]
    }

    var body: some View {
        ToolScaffold {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    if let errorMessage {
                        InlineError(message: errorMessage)
                    }

                    HStack(spacing: 6) {
                        TextField("输入数值，可带 0x / 0b / 0o 前缀和正负号", text: $input)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 13, design: .monospaced))
                            .frame(maxWidth: 420)
                        ActionButton(symbol: "doc.on.clipboard", title: "粘贴", help: "从剪贴板粘贴") {
                            if let text = NSPasteboard.general.string(forType: .string) { input = text }
                        }
                        ActionButton(symbol: "xmark", title: "清空") { input = "" }
                        Spacer(minLength: 0)
                    }

                    // 结果表必须独占整行：64 bit 的二进制有 64 个字符，
                    // 并排分栏时值列只有 ~200pt，会被 lineLimit(2) 折成
                    // 两行，把「有效位」整行顶出可视区。字节序挪到位视图
                    // 卡片底部，信息一点没少，版面反而更连贯。
                    ResultTable(
                        headers: ["进制", "值"],
                        rows: rows,
                        emptyMessage: input.isEmpty ? "输入数值以查看结果" : "无法解析"
                    )

                    PaneBox(
                        "位视图（\(bitWidth.rawValue) bit，负数按补码，点击翻转）",
                        headerAccessory: AnyView(CopyButton(value: bitView, title: "复制")),
                        fitsContent: true
                    ) {
                        bitGrid
                            .padding(.vertical, 10)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } controls: {
            OptionBar {
                Picker("", selection: $sourceBase) {
                    Text("2").tag(2)
                    Text("8").tag(8)
                    Text("10").tag(10)
                    Text("16").tag(16)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 180)

                Picker("", selection: $bitWidth) {
                    ForEach(BitWidth.allCases, id: \.self) { Text("\( $0.rawValue ) bit").tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)

                if value != nil {
                    StatChip(label: "有效位", value: "\(effectiveBitCount) bit")
                }
            }
        }
        .onAppear { seedDemoIfNeeded() }
    }
}

// MARK: - String transform

/// 字符串变换。布局对齐 DevToys 的 Text Utilities：
/// 左侧多行输入、右侧多行输出，顶部下拉切换操作，输出实时跟随。
///
/// 两类操作：
/// 1. **命名风格**（camelCase / snake_case …）：逐行拆词再重组，多行输入
///    时每行各自转换，行数严格对齐——整段一起拆会把跨行的词拼在一起。
/// 2. **文本操作**（反转 / 排序 / 去重 …）：按各操作自己的语义作用于
///    整段文本或逐行，具体见实现处的注释。
struct StringTransformToolView: View {
    /// 顶部可选的全部操作。分成两组只是为了菜单里好找，
    /// 实际处理逻辑统一走 `apply(_:to:)`。
    enum Operation: String, CaseIterable, Identifiable {
        // 命名风格
        case camelCase = "camelCase"
        case pascalCase = "PascalCase"
        case snakeCase = "snake_case"
        case kebabCase = "kebab-case"
        case constantCase = "CONSTANT_CASE"
        case dotCase = "dot.case"
        case titleCase = "Title Case"
        case upperCase = "大写"
        case lowerCase = "小写"

        // 文本操作
        case reverse = "反转字符"
        case trimLines = "逐行去空白"
        case removeSpaces = "删除所有空格"
        case collapseSpaces = "压缩多余空白"
        case joinLines = "合并为单行"
        case sortLines = "按行排序"
        case dedupeLines = "按行去重"
        case reverseLines = "反转行序"
        case numberLines = "添加行号"
        case removeBlankLines = "删除空行"
        case sortWords = "按词排序"
        case swapCase = "大小写互换"
        case statistics = "文本统计"

        var id: String { rawValue }

        /// 命名风格走「逐行拆词 + 重组」，其余是通用文本操作。
        var isNamingStyle: Bool {
            switch self {
            case .camelCase, .pascalCase, .snakeCase, .kebabCase, .constantCase,
                 .dotCase, .titleCase, .upperCase, .lowerCase:
                return true
            case .reverse, .trimLines, .removeSpaces, .collapseSpaces, .joinLines,
                 .sortLines, .dedupeLines, .reverseLines, .numberLines,
                 .removeBlankLines, .sortWords, .swapCase, .statistics:
                return false
            }
        }

        static var namingStyles: [Operation] { allCases.filter(\.isNamingStyle) }
        static var textOperations: [Operation] { allCases.filter { !$0.isNamingStyle } }

        /// 截图脚本习惯传枚举 case 名（`sortLines`），而 `rawValue` 是中文
        /// 显示名。`String(describing:)` 对无关联值的 enum 正好返回 case
        /// 名，用它兜底比手写 22 项别名表更不容易漏。
        static func parse(_ raw: String) -> Operation? {
            if let op = Operation(rawValue: raw) { return op }
            return allCases.first { String(describing: $0) == raw }
        }
    }

    @State private var input = ""
    @State private var operation: Operation = .pascalCase

    /// 仅用于截图验证。种子必须种在 `onAppear`：SwiftUI 会为同一页面创建
    /// 多个视图实例，放 `init` 可能作用在最终没上屏的那个上。
    nonisolated(unsafe) private static var demoSeedCount = 0

    private func seedDemoIfNeeded() {
        let env = ProcessInfo.processInfo.environment
        guard let seed = env["DEVTOYS_CASE_INPUT"] else { return }
        guard Self.demoSeedCount == 0 else { return }
        Self.demoSeedCount += 1
        guard input.isEmpty else { return }
        input = seed
        // 新变量名优先；旧的 STYLE 也认，便于沿用之前的截图脚本。
        if let raw = env["DEVTOYS_CASE_OP"] ?? env["DEVTOYS_CASE_STYLE"],
           let parsed = Operation.parse(raw) {
            operation = parsed
        }
    }

    // MARK: 拆词

    /// 把标识符拆成词。`getUserName` → get | User | Name，
    /// `HTTP` + `Server` 这种连续大写会在小写出现处断开。
    static func words(in text: String) -> [String] {
        let characters = Array(text)
        var result: [String] = []
        var current = ""
        var index = 0

        func flush() {
            if !current.isEmpty {
                result.append(current)
                current = ""
            }
        }

        while index < characters.count {
            let character = characters[index]

            guard character.isLetter || character.isNumber else {
                flush()
                index += 1
                continue
            }

            if character.isUppercase, let last = current.last {
                let prevIsLowerOrDigit = last.isLowercase || last.isNumber
                let nextIsLower = index + 1 < characters.count && characters[index + 1].isLowercase
                // getUserName → get | User | Name
                // HTTPServer  → HTTP | Server
                if prevIsLowerOrDigit || (last.isUppercase && nextIsLower) {
                    flush()
                }
            }

            current.append(character)
            index += 1
        }

        flush()
        return result
    }

    /// 单行命名风格转换。没有字母数字（空行、纯符号）时返回空串，
    /// 保证逐行转换的行数严格对齐。
    static func namingConvert(line: String, to style: Operation) -> String {
        let parts = words(in: line)
        guard !parts.isEmpty else { return "" }

        let lower = parts.map { $0.lowercased() }
        let capitalized = parts.map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }

        switch style {
        case .camelCase:
            // 第一个词小写、后续词首字母大写，直接连写。
            return capitalized.enumerated()
                .map { $0.offset == 0 ? lower[0] : $0.element }
                .joined()
        case .pascalCase:
            return capitalized.joined()
        case .snakeCase:
            return lower.joined(separator: "_")
        case .kebabCase:
            return lower.joined(separator: "-")
        case .constantCase:
            return parts.map { $0.uppercased() }.joined(separator: "_")
        case .dotCase:
            return lower.joined(separator: ".")
        case .titleCase:
            return capitalized.joined(separator: " ")
        case .upperCase:
            return parts.joined(separator: " ").uppercased()
        case .lowerCase:
            return lower.joined(separator: " ")
        default:
            return line
        }
    }

    // MARK: 行处理

    /// 行级操作用的拆分。输入以换行结尾时 `components` 会多出一个空串，
    /// 行操作里必须去掉，否则排序会把它顶到第一行、反转会跑到最前面。
    /// 命名风格不用这个——它要保留原始行数。
    private static func lines(of text: String) -> [String] {
        var parts = text.components(separatedBy: "\n")
        if parts.last == "" { parts.removeLast() }
        return parts
    }

    /// 统一入口。命名风格逐行转换，文本操作按各自语义处理整段。
    static func apply(_ op: Operation, to text: String) -> String {
        guard !text.isEmpty else { return "" }

        if op.isNamingStyle {
            return text.components(separatedBy: "\n")
                .map { namingConvert(line: $0, to: op) }
                .joined(separator: "\n")
        }

        switch op {
        case .reverse:
            // 整体反转字符（含换行），不是逐行反转。
            return String(text.reversed())

        case .trimLines:
            // 逐行去掉首尾空白，行数与空行都保留。
            return text.components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .joined(separator: "\n")

        case .removeSpaces:
            // 只删空格和制表符，换行保留——「删除所有空格」不该把行粘起来。
            return text
                .replacingOccurrences(of: " ", with: "")
                .replacingOccurrences(of: "\t", with: "")

        case .collapseSpaces:
            // 每行内连续空格/制表压成一个，再去掉行首尾（否则行首会留 1 个空格）。
            return text.components(separatedBy: "\n")
                .map { line in
                    line.replacingOccurrences(of: "[ \t]+", with: " ", options: .regularExpression)
                        .trimmingCharacters(in: .whitespaces)
                }
                .joined(separator: "\n")

        case .joinLines:
            // 所有空白（含换行）压成单空格，整段变成一行。
            return text
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)

        case .sortLines:
            // 按本地化规则排序，数字按大小而非字典序（10 排在 9 之后）。
            return lines(of: text)
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                .joined(separator: "\n")

        case .dedupeLines:
            // 去重但保留首次出现的顺序，输出顺序和肉眼扫读一致。
            var seen = Set<String>()
            var kept: [String] = []
            for line in lines(of: text) where seen.insert(line).inserted {
                kept.append(line)
            }
            return kept.joined(separator: "\n")

        case .reverseLines:
            return lines(of: text).reversed().joined(separator: "\n")

        case .numberLines:
            // 只给非空行编号，空行原样留空。
            //
            // 之前空行也编号，输出会是「1. a / 2. / 3. / 4. b」——孤零零
            // 一个 `2.` 后面没有内容，看着像内容被吞了。空行本来就没有
            // 可编号的东西，跳过它更符合直觉。
            let source = lines(of: text)
            let width = String(source.count).count
            var counter = 0
            return source.map { line -> String in
                guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return line }
                counter += 1
                return String(format: "%\(width)d. ", counter) + line
            }
            .joined(separator: "\n")

        case .removeBlankLines:
            // 只留非空行；「空」按去空白后为空判定，纯空格行也算空行。
            return lines(of: text)
                .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                .joined(separator: "\n")

        case .sortWords:
            // 整段按空白切词后排序，用单空格连接——结果是「词表」，
            // 行结构不再保留，这一项本来的用途就是整理词列表。
            return text
                .split { $0.isWhitespace }
                .map(String.init)
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                .joined(separator: " ")

        case .swapCase:
            // 逐字符反转大小写，非字母原样保留。
            return String(text.map { character in
                guard character.isLetter else { return character }
                let flipped = character.isUppercase
                    ? character.lowercased()
                    : character.uppercased()
                return Character(flipped)
            })

        case .statistics:
            // 统计结果本身就是要给人看的产物，直接输出成多行报告。
            let characters = text.count
            let nonWhitespace = text.filter { !$0.isWhitespace }.count
            let words = text.split { $0.isWhitespace }.count
            let rows = text.components(separatedBy: "\n")
            let nonEmptyRows = rows.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
            // 别用空格填充做对齐：中文在等宽字体里占两个西文字符宽，
            // 「字符数（不含空白）」这种长中文标签后面补空格照样错位，
            // 反而像是格式坏了。冒号分隔最稳。
            let longest = rows.map(\.count).max() ?? 0
            return [
                "字符数: \(characters)",
                "字符数（不含空白）: \(nonWhitespace)",
                "词数: \(words)",
                "行数: \(rows.count)",
                "非空行数: \(nonEmptyRows)",
                "最长行长: \(longest)",
                "UTF-8 字节数: \(text.utf8.count)"
            ].joined(separator: "\n")

        default:
            return text
        }
    }

    private var output: String {
        Self.apply(operation, to: input)
    }

    /// 命名风格统计拆出的词数；文本操作统计字符与行数。
    /// 多行时逐行累加，不能对整段 `words(in:)`——换行会被当分隔符，
    /// 跨行的词会被拼成一个。
    private var statText: String? {
        guard !input.isEmpty else { return nil }
        if operation.isNamingStyle {
            let count = input.components(separatedBy: "\n")
                .reduce(0) { $0 + Self.words(in: $1).count }
            return "\(count) 个词"
        }
        return "\(input.count) 字符 · \(input.components(separatedBy: "\n").count) 行"
    }

    /// 一组可选操作：行首一个小标题，后面 chip 平铺，放不下自动换行。
    private func chipRow(_ title: String, _ operations: [Operation]) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.tertiary)
                // 固定宽度让两组 chips 左边缘对齐，扫读时不会一高一低。
                .frame(width: 52, alignment: .leading)
                .padding(.top, 4)
            FlowLayout(spacing: 4, lineSpacing: 5) {
                ForEach(operations) { op in
                    ChipToggle(title: op.rawValue, isSelected: op == operation) {
                        operation = op
                    }
                }
            }
        }
    }

    var body: some View {
        ToolScaffold {
            // 两栏等宽：`maxWidth: .infinity` 让 HStack 自动均分，
            // 左右两个 PaneBox 默认吃满剩余高度，编辑器随窗口拉伸。
            HStack(alignment: .top, spacing: Theme.gap) {
                PaneBox(
                    "输入",
                    headerAccessory: AnyView(
                        HStack(spacing: 6) {
                            ActionButton(symbol: "doc.on.clipboard", title: "粘贴") {
                                if let text = NSPasteboard.general.string(forType: .string) {
                                    input = text
                                }
                            }
                            ActionButton(symbol: "sparkles", title: "示例") {
                                input = "getUserName\nuser_profile\nHTTPServer"
                            }
                            ActionButton(symbol: "xmark", title: "清空") { input = "" }
                        }
                    )
                ) {
                    CodeEditor(
                        text: $input,
                        placeholder: "每行一个标识符或一段文本"
                    )
                }

                PaneBox(
                    "输出 · \(operation.rawValue)",
                    headerAccessory: AnyView(CopyButton(value: output, title: "复制"))
                ) {
                    CodeEditor(
                        text: .constant(output),
                        isEditable: false,
                        placeholder: "转换结果会实时出现在这里"
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } controls: {
            // 22 个操作全塞进一个下拉，展开后比屏幕还长，还遮住正在看的
            // 输入输出。改成两组平铺 chip：一眼能看到全部选项，点一下就切，
            // 不再需要「展开—滚动—找—点」四步。窗口变窄时 FlowLayout 自动换行。
            OptionBar {
                // 统计信息放在整个控件区的最右侧、顶部对齐。
                // 之前它跟在第一组 chips 的同一行末尾，窗口一窄 chip 换行，
                // 它就被夹在两行 chip 中间，看着像是「命名风格」组的一项。
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 7) {
                        chipRow("命名风格", Operation.namingStyles)
                        chipRow("文本操作", Operation.textOperations)
                    }
                    Spacer(minLength: 0)

                    if let statText {
                        StatChip(
                            label: operation.isNamingStyle ? "拆出" : "长度",
                            value: statText
                        )
                        .fixedSize()
                        .padding(.top, 3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear { seedDemoIfNeeded() }
    }
}
