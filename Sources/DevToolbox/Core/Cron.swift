import Foundation

enum CronDialect: String, Equatable {
    /// 5 字段：分 时 日 月 周（Vixie cron）。
    case unix = "Unix"
    /// 6/7 字段：秒 分 时 日 月 周 [年]（Quartz）。
    case quartz = "Quartz"
}

enum CronError: Error, CustomStringConvertible, Equatable {
    case emptyExpression
    case fieldCount(Int)
    case unknownMacro(String)
    case unsupportedMacro(String)
    case emptyField(String)
    case invalidField(field: String, token: String, reason: String)
    case outOfRange(field: String, value: Int, range: ClosedRange<Int>)
    case invalidStep(field: String, token: String)
    case invalidRange(field: String, token: String)
    case quartzDayConflict(dayOfMonth: String, dayOfWeek: String)

    var description: String {
        switch self {
        case .emptyExpression:
            return "请输入 cron 表达式"
        case .fieldCount(let count):
            return "需要 5 个字段（Unix：分 时 日 月 周）或 6/7 个字段（Quartz：秒 分 时 日 月 周 [年]），当前 \(count) 个"
        case .unknownMacro(let token):
            return "未知的宏：\(token)（可用 @yearly @monthly @weekly @daily @hourly）"
        case .unsupportedMacro(let token):
            return "\(token) 没有固定触发时间，无法解析"
        case .emptyField(let field):
            return "\(field)字段为空"
        case .invalidField(let field, let token, let reason):
            return "\(field)字段「\(token)」无效：\(reason)"
        case .outOfRange(let field, let value, let range):
            return "\(field)字段的值 \(value) 超出范围 \(range.lowerBound)-\(range.upperBound)"
        case .invalidStep(let field, let token):
            return "\(field)字段「\(token)」的步长必须是正整数"
        case .invalidRange(let field, let token):
            return "\(field)字段「\(token)」的范围无效（起点必须不大于终点）"
        case .quartzDayConflict(let dayOfMonth, let dayOfWeek):
            return "Quartz 要求「日」和「星期」恰好一个为 ?（当前 日=\(dayOfMonth)，星期=\(dayOfWeek)）"
        }
    }
}

/// cron 表达式，同时支持两种语法：
///
/// - **Unix（5 字段）**：`分 时 日 月 周`。日/周沿用 Vixie 语义——任一字段以
///   `*`/`?` 开头则两者 AND，否则 OR（`0 0 1 * 1` = 每月 1 日**或**每周一）。
///   星期 0/7 = 周日。
/// - **Quartz（6/7 字段）**：`秒 分 时 日 月 周 [年]`。星期 1 = 周日 … 7 = 周六
///   （与 Unix 不同）；日/周必须恰好一个为 `?`；日字段支持 `L`、`L-n`、`W`、
///   `LW`，周字段支持 `L`（最后一个星期几）与 `#`（第几个星期几）。
struct CronExpression: Equatable {
    enum DayOfMonthRule: Equatable {
        case list([Int])
        /// 当月最后一天往前 `offset` 天（`L` / `L-3`）。
        case lastDay(offset: Int)
        /// 当月最后一个工作日（`LW`）。
        case lastWeekday
        /// 离指定日期最近的工作日（`15W`）。
        case nearestWeekday(Int)
    }

    enum DayOfWeekRule: Equatable {
        /// 0 = 周日 … 6 = 周六。
        case list([Int])
        /// 当月最后一个指定星期几（`5L`）。
        case last(Int)
        /// 当月第 n 个指定星期几（`5#2`）。
        case nth(Int, Int)
    }

    let dialect: CronDialect
    let source: String
    let secondRaw: String
    let minuteRaw: String
    let hourRaw: String
    let dayOfMonthRaw: String
    let monthRaw: String
    let dayOfWeekRaw: String
    let yearRaw: String?

    let seconds: [Int]
    let minutes: [Int]
    let hours: [Int]
    let daysOfMonth: [Int]
    let lastDayOfMonth: Bool
    let months: [Int]
    /// 0 = 周日 … 6 = 周六（两种语法内部都归一到这套编号）。
    let daysOfWeek: [Int]
    /// nil 表示任意年份（Unix 恒为 nil）。
    let years: [Int]?
    /// 字段是否以 `*` / `?` 开头（Unix 日/周 AND/OR 语义用）。
    let domStar: Bool
    let dowStar: Bool
    let domRule: DayOfMonthRule
    let dowRule: DayOfWeekRule

    /// 下一次触发时间是否需要显示到秒。
    var includesSeconds: Bool { seconds != [0] }

    // MARK: - 解析

    private struct ParsedField {
        var values: Set<Int>
        var isStar: Bool
        var lastDay: Bool
    }

    private static let macros: [String: String] = [
        "@yearly": "0 0 1 1 *",
        "@annually": "0 0 1 1 *",
        "@monthly": "0 0 1 * *",
        "@weekly": "0 0 * * 0",
        "@daily": "0 0 * * *",
        "@midnight": "0 0 * * *",
        "@hourly": "0 * * * *"
    ]

    private static let monthNames: [String: Int] = [
        "JAN": 1, "FEB": 2, "MAR": 3, "APR": 4, "MAY": 5, "JUN": 6,
        "JUL": 7, "AUG": 8, "SEP": 9, "OCT": 10, "NOV": 11, "DEC": 12
    ]

    /// Unix 星期：0/7 = 周日。
    private static let unixWeekdayNames: [String: Int] = [
        "SUN": 0, "MON": 1, "TUE": 2, "WED": 3, "THU": 4, "FRI": 5, "SAT": 6
    ]

    /// Quartz 星期：1 = 周日 … 7 = 周六。
    private static let quartzWeekdayNames: [String: Int] = [
        "SUN": 1, "MON": 2, "TUE": 3, "WED": 4, "THU": 5, "FRI": 6, "SAT": 7
    ]

    static func parse(_ raw: String) throws -> CronExpression {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CronError.emptyExpression }

        var text = trimmed
        if text.hasPrefix("@") {
            let lower = text.lowercased()
            if lower == "@reboot" { throw CronError.unsupportedMacro(text) }
            guard let expanded = macros[lower] else { throw CronError.unknownMacro(text) }
            text = expanded
        }

        let parts = text.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
            .map(String.init)

        switch parts.count {
        case 5:
            return try parseUnix(parts, source: trimmed)
        case 6, 7:
            return try parseQuartz(parts, source: trimmed)
        default:
            throw CronError.fieldCount(parts.count)
        }
    }

    private static func parseUnix(_ parts: [String], source: String) throws -> CronExpression {
        let minute = try parseField(parts[0], field: "分钟", range: 0...59)
        let hour = try parseField(parts[1], field: "小时", range: 0...23)
        let dom = try parseField(
            parts[2], field: "日", range: 1...31, allowQuestion: true, allowLastDay: true
        )
        let month = try parseField(parts[3], field: "月", range: 1...12, names: monthNames)
        var dow = try parseField(
            parts[4], field: "星期", range: 0...7, names: unixWeekdayNames, allowQuestion: true
        )
        // Unix 里 7 也代表周日。
        if dow.values.remove(7) != nil { dow.values.insert(0) }

        let days = dom.values.sorted()
        let weekdays = dow.values.sorted()
        return CronExpression(
            dialect: .unix,
            source: source,
            secondRaw: "0",
            minuteRaw: parts[0],
            hourRaw: parts[1],
            dayOfMonthRaw: parts[2],
            monthRaw: parts[3],
            dayOfWeekRaw: parts[4],
            yearRaw: nil,
            seconds: [0],
            minutes: minute.values.sorted(),
            hours: hour.values.sorted(),
            daysOfMonth: days,
            lastDayOfMonth: dom.lastDay,
            months: month.values.sorted(),
            daysOfWeek: weekdays,
            years: nil,
            domStar: dom.isStar,
            dowStar: dow.isStar,
            domRule: dom.lastDay ? .lastDay(offset: 0) : .list(days),
            dowRule: .list(weekdays)
        )
    }

    private static func parseQuartz(_ parts: [String], source: String) throws -> CronExpression {
        let second = try parseField(parts[0], field: "秒", range: 0...59)
        let minute = try parseField(parts[1], field: "分钟", range: 0...59)
        let hour = try parseField(parts[2], field: "小时", range: 0...23)
        let dom = try parseQuartzDayOfMonth(parts[3])
        let month = try parseField(parts[4], field: "月", range: 1...12, names: monthNames)
        let dow = try parseQuartzDayOfWeek(parts[5])

        let domRaw = parts[3].trimmingCharacters(in: .whitespaces)
        let dowRaw = parts[5].trimmingCharacters(in: .whitespaces)
        let domQuestion = domRaw == "?"
        let dowQuestion = dowRaw == "?"
        guard domQuestion != dowQuestion else {
            throw CronError.quartzDayConflict(dayOfMonth: domRaw, dayOfWeek: dowRaw)
        }

        var yearRaw: String?
        var years: [Int]?
        if parts.count == 7 {
            let token = parts[6].trimmingCharacters(in: .whitespaces)
            yearRaw = token
            if token != "*" {
                let parsed = try parseField(token, field: "年", range: 1970...2199)
                years = parsed.values.sorted()
            }
        }

        return CronExpression(
            dialect: .quartz,
            source: source,
            secondRaw: parts[0],
            minuteRaw: parts[1],
            hourRaw: parts[2],
            dayOfMonthRaw: domRaw,
            monthRaw: parts[4],
            dayOfWeekRaw: dowRaw,
            yearRaw: yearRaw,
            seconds: second.values.sorted(),
            minutes: minute.values.sorted(),
            hours: hour.values.sorted(),
            daysOfMonth: dom.values,
            lastDayOfMonth: dom.lastDay,
            months: month.values.sorted(),
            daysOfWeek: dow.values,
            years: years,
            domStar: dom.star,
            dowStar: dow.star,
            domRule: dom.rule,
            dowRule: dow.rule
        )
    }

    private struct ParsedQuartzDayOfMonth {
        let rule: DayOfMonthRule
        let values: [Int]
        let lastDay: Bool
        let star: Bool
    }

    private static func parseQuartzDayOfMonth(_ raw: String) throws -> ParsedQuartzDayOfMonth {
        let token = raw.trimmingCharacters(in: .whitespaces)
        guard !token.isEmpty else { throw CronError.emptyField("日") }
        let upper = token.uppercased()

        if upper == "?" {
            let all = Array(1...31)
            return ParsedQuartzDayOfMonth(rule: .list(all), values: all, lastDay: false, star: true)
        }
        if upper == "L" {
            return ParsedQuartzDayOfMonth(rule: .lastDay(offset: 0), values: [], lastDay: true, star: false)
        }
        if upper == "LW" {
            return ParsedQuartzDayOfMonth(rule: .lastWeekday, values: [], lastDay: false, star: false)
        }
        if upper.hasPrefix("L-") {
            let rest = String(upper.dropFirst(2))
            guard let offset = Int(rest), (0...30).contains(offset) else {
                throw CronError.invalidField(field: "日", token: token, reason: "L- 后必须是 0-30 的偏移天数")
            }
            return ParsedQuartzDayOfMonth(rule: .lastDay(offset: offset), values: [], lastDay: true, star: false)
        }
        if upper.hasSuffix("W") {
            let prefix = String(upper.dropLast())
            guard let day = Int(prefix), (1...31).contains(day) else {
                throw CronError.invalidField(field: "日", token: token, reason: "W 前必须是 1-31 的日期")
            }
            return ParsedQuartzDayOfMonth(rule: .nearestWeekday(day), values: [], lastDay: false, star: false)
        }
        if upper.contains("W") || upper.contains("L") || upper.contains("#") {
            throw CronError.invalidField(field: "日", token: token, reason: "L / W / # 不能与列表、范围或步长混用")
        }

        let parsed = try parseField(token, field: "日", range: 1...31)
        let values = parsed.values.sorted()
        return ParsedQuartzDayOfMonth(rule: .list(values), values: values, lastDay: false, star: parsed.isStar)
    }

    private struct ParsedQuartzDayOfWeek {
        let rule: DayOfWeekRule
        let values: [Int]
        let star: Bool
    }

    private static func parseQuartzDayOfWeek(_ raw: String) throws -> ParsedQuartzDayOfWeek {
        let token = raw.trimmingCharacters(in: .whitespaces)
        guard !token.isEmpty else { throw CronError.emptyField("星期") }
        let upper = token.uppercased()

        if upper == "?" {
            let all = Array(0...6)
            return ParsedQuartzDayOfWeek(rule: .list(all), values: all, star: true)
        }
        // Quartz 文档：星期字段里单独的 L 等价于 7（周六），不是「最后一个周六」。
        if upper == "L" {
            return ParsedQuartzDayOfWeek(rule: .list([6]), values: [6], star: false)
        }
        if upper.hasSuffix("L") {
            let prefix = String(upper.dropLast())
            guard let rawDay = quartzWeekdayValue(prefix) else {
                throw CronError.invalidField(field: "星期", token: token, reason: "L 前必须是 1-7 或星期缩写")
            }
            let canonical = rawDay - 1
            return ParsedQuartzDayOfWeek(rule: .last(canonical), values: [canonical], star: false)
        }
        if upper.contains("#") {
            let pieces = upper.split(separator: "#", omittingEmptySubsequences: false).map(String.init)
            guard pieces.count == 2, let occurrence = Int(pieces[1]), (1...5).contains(occurrence) else {
                throw CronError.invalidField(field: "星期", token: token, reason: "# 后必须是 1-5 的序号")
            }
            guard let rawDay = quartzWeekdayValue(pieces[0]) else {
                throw CronError.invalidField(field: "星期", token: token, reason: "# 前必须是 1-7 或星期缩写")
            }
            let canonical = rawDay - 1
            return ParsedQuartzDayOfWeek(rule: .nth(canonical, occurrence), values: [canonical], star: false)
        }
        if upper.contains("L") || upper.contains("W") {
            throw CronError.invalidField(field: "星期", token: token, reason: "L / # 不能与列表、范围或步长混用")
        }

        let parsed = try parseField(token, field: "星期", range: 1...7, names: quartzWeekdayNames)
        // Quartz 1 = 周日 … 7 = 周六 → 内部统一成 0 = 周日 … 6 = 周六。
        let canonical = parsed.values.map { $0 - 1 }.sorted()
        return ParsedQuartzDayOfWeek(rule: .list(canonical), values: canonical, star: parsed.isStar)
    }

    /// 把 Quartz 星期值（1-7 或 SUN-SAT / 全称）解析成 1-7。
    private static func quartzWeekdayValue(_ raw: String) -> Int? {
        let text = raw.trimmingCharacters(in: .whitespaces).uppercased()
        if let number = Int(text), (1...7).contains(number) { return number }
        if let exact = quartzWeekdayNames[text] { return exact }
        if text.count >= 3, let abbreviated = quartzWeekdayNames[String(text.prefix(3))] { return abbreviated }
        return nil
    }

    private static func parseField(
        _ raw: String,
        field: String,
        range: ClosedRange<Int>,
        names: [String: Int]? = nil,
        allowQuestion: Bool = false,
        allowLastDay: Bool = false
    ) throws -> ParsedField {
        let token = raw.trimmingCharacters(in: .whitespaces)
        guard !token.isEmpty else { throw CronError.emptyField(field) }

        let isStar = token.hasPrefix("*") || (allowQuestion && token == "?")
        var values = Set<Int>()
        var lastDay = false

        let items = token.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        for item in items {
            let piece = item.trimmingCharacters(in: .whitespaces)
            guard !piece.isEmpty else {
                throw CronError.invalidField(field: field, token: token, reason: "列表里有空项")
            }
            if allowLastDay && piece.uppercased() == "L" {
                lastDay = true
                continue
            }

            let slashParts = piece.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard slashParts.count <= 2 else {
                throw CronError.invalidField(field: field, token: piece, reason: "斜杠过多")
            }
            let base = slashParts[0]
            var step = 1
            if slashParts.count == 2 {
                guard let parsedStep = Int(slashParts[1]), parsedStep > 0 else {
                    throw CronError.invalidStep(field: field, token: piece)
                }
                step = parsedStep
            }

            let low: Int
            let high: Int
            if base == "*" || (allowQuestion && base == "?") {
                low = range.lowerBound
                high = range.upperBound
            } else if base.contains("-") {
                let bounds = base.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
                guard bounds.count == 2 else {
                    throw CronError.invalidRange(field: field, token: piece)
                }
                low = try parseValue(bounds[0], field: field, token: piece, names: names)
                high = try parseValue(bounds[1], field: field, token: piece, names: names)
                guard low <= high else {
                    throw CronError.invalidRange(field: field, token: piece)
                }
            } else {
                let value = try parseValue(base, field: field, token: piece, names: names)
                low = value
                // `5/15` 视为「从 5 到最大值，每 15 步」。
                high = slashParts.count == 2 ? range.upperBound : value
            }

            guard low >= range.lowerBound, high <= range.upperBound else {
                let bad = low < range.lowerBound ? low : high
                throw CronError.outOfRange(field: field, value: bad, range: range)
            }

            var value = low
            while value <= high {
                values.insert(value)
                value += step
            }
        }

        return ParsedField(values: values, isStar: isStar, lastDay: lastDay)
    }

    private static func parseValue(
        _ raw: String,
        field: String,
        token: String,
        names: [String: Int]?
    ) throws -> Int {
        let text = raw.trimmingCharacters(in: .whitespaces)
        if let number = Int(text) { return number }
        if let names {
            let upper = text.uppercased()
            if let exact = names[upper] { return exact }
            let prefix = String(upper.prefix(3))
            if upper.count >= 3, let abbreviated = names[prefix] { return abbreviated }
        }
        throw CronError.invalidField(field: field, token: token, reason: "「\(raw)」不是数字或已知名称")
    }

    // MARK: - 下次触发时间

    /// 从 `date` 之后（严格大于）开始计算接下来的 `count` 次触发时间。
    func nextRuns(from date: Date, count: Int, calendar: Calendar = .current) -> [Date] {
        guard count > 0,
              !seconds.isEmpty, !minutes.isEmpty, !hours.isEmpty, !months.isEmpty else { return [] }
        let cal = calendar
        let fromComps = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        guard let fromYear = fromComps.year else { return [] }
        let startDay = cal.startOfDay(for: date)

        let lastYear: Int
        if let years, let maxYear = years.max() {
            lastYear = max(maxYear, fromYear)
        } else {
            // 最多看 8 年：足够覆盖 2 月 29 日这种跨闰年的表达式。
            lastYear = fromYear + 8
        }
        let maxDays = 366 * max(1, lastYear - fromYear + 1) + 1

        var results: [Date] = []
        for dayOffset in 0..<maxDays {
            guard let dayDate = cal.date(byAdding: .day, value: dayOffset, to: startDay) else { break }
            let dc = cal.dateComponents([.year, .month, .day, .weekday], from: dayDate)
            guard let year = dc.year, let month = dc.month, let day = dc.day, let weekday = dc.weekday else {
                continue
            }
            if year > lastYear { break }
            if let years, !years.contains(year) { continue }
            guard months.contains(month) else { continue }

            let dayMatch: Bool
            if dialect == .unix {
                let domMatch = domMatches(dayDate: dayDate, year: year, month: month, day: day, calendar: cal)
                let dowMatch = daysOfWeek.contains(weekday - 1)
                dayMatch = (domStar || dowStar) ? (domMatch && dowMatch) : (domMatch || dowMatch)
            } else if dayOfMonthRaw == "?" {
                dayMatch = dowMatches(dayDate: dayDate, year: year, month: month, day: day, weekday: weekday - 1, calendar: cal)
            } else {
                dayMatch = domMatches(dayDate: dayDate, year: year, month: month, day: day, calendar: cal)
            }
            guard dayMatch else { continue }

            for hour in hours {
                if dayOffset == 0, let fromHour = fromComps.hour, hour < fromHour { continue }
                for minute in minutes {
                    if dayOffset == 0, let fromHour = fromComps.hour, let fromMinute = fromComps.minute {
                        if hour == fromHour && minute < fromMinute { continue }
                    }
                    for second in seconds {
                        if dayOffset == 0, let fromHour = fromComps.hour,
                           let fromMinute = fromComps.minute, let fromSecond = fromComps.second {
                            if hour == fromHour && minute == fromMinute && second < fromSecond { continue }
                        }
                        var candidateComps = DateComponents()
                        candidateComps.year = year
                        candidateComps.month = month
                        candidateComps.day = day
                        candidateComps.hour = hour
                        candidateComps.minute = minute
                        candidateComps.second = second
                        guard let candidate = cal.date(from: candidateComps) else { continue }
                        // 夏令时切换可能把不存在的本地时间推到别的钟点，校验一下。
                        let check = cal.dateComponents([.hour, .minute, .second], from: candidate)
                        guard check.hour == hour, check.minute == minute, check.second == second else { continue }
                        guard candidate > date else { continue }
                        results.append(candidate)
                        if results.count >= count { return results }
                    }
                }
            }
        }
        return results
    }

    private func domMatches(
        dayDate: Date,
        year: Int,
        month: Int,
        day: Int,
        calendar: Calendar
    ) -> Bool {
        switch domRule {
        case .list(let days):
            return days.contains(day)
        case .lastDay(let offset):
            return day == Self.daysInMonth(year: year, month: month, calendar: calendar) - offset
        case .lastWeekday:
            let last = Self.daysInMonth(year: year, month: month, calendar: calendar)
            var target = last
            while target >= 1 {
                if let weekday = Self.weekday(year: year, month: month, day: target, calendar: calendar),
                   (2...6).contains(weekday) { // 周一(2) … 周五(6)
                    break
                }
                target -= 1
            }
            return day == target
        case .nearestWeekday(let targetDay):
            return day == Self.nearestWeekday(
                year: year, month: month, target: targetDay, calendar: calendar
            )
        }
    }

    private func dowMatches(
        dayDate: Date,
        year: Int,
        month: Int,
        day: Int,
        weekday: Int,
        calendar: Calendar
    ) -> Bool {
        switch dowRule {
        case .list(let days):
            return days.contains(weekday)
        case .last(let target):
            guard weekday == target else { return false }
            return day + 7 > Self.daysInMonth(year: year, month: month, calendar: calendar)
        case .nth(let target, let n):
            guard weekday == target else { return false }
            return (day - 1) / 7 + 1 == n
        }
    }

    private static func daysInMonth(year: Int, month: Int, calendar: Calendar) -> Int {
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = 1
        guard let date = calendar.date(from: comps),
              let range = calendar.range(of: .day, in: .month, for: date) else { return 30 }
        return range.count
    }

    /// Calendar 的 weekday：1 = 周日 … 7 = 周六。
    private static func weekday(year: Int, month: Int, day: Int, calendar: Calendar) -> Int? {
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        guard let date = calendar.date(from: comps) else { return nil }
        return calendar.component(.weekday, from: date)
    }

    /// Quartz 的 `W`：离目标日最近的工作日（周末不跨月，1 号周六顺延到 3 号周一）。
    private static func nearestWeekday(year: Int, month: Int, target: Int, calendar: Calendar) -> Int {
        let last = daysInMonth(year: year, month: month, calendar: calendar)
        let day = min(max(target, 1), last)
        guard let weekday = weekday(year: year, month: month, day: day, calendar: calendar) else {
            return day
        }
        switch weekday {
        case 7: // 周六
            return day == 1 ? min(3, last) : day - 1
        case 1: // 周日
            return day == last ? max(1, day - 2) : day + 1
        default:
            return day
        }
    }

    private static func isLastDayOfMonth(_ dayDate: Date, calendar: Calendar) -> Bool {
        guard let next = calendar.date(byAdding: .day, value: 1, to: dayDate) else { return false }
        return calendar.component(.month, from: next) != calendar.component(.month, from: dayDate)
    }

    // MARK: - 文字说明

    var summary: String {
        let clock = clockText
        let rawDayPart = dayPartText
        let yearSuffix: String
        if let years, !years.isEmpty {
            yearSuffix = "（\(Self.compressRanges(years)) 年）"
        } else {
            yearSuffix = ""
        }

        var monthPrefix = months.count == 12 ? "" : "\(Self.compressRanges(months)) 月 "
        var dayPart = rawDayPart
        if months.count < 12, dayPart.hasPrefix("每月") {
            // 「3 月 每月 1 日」太啰嗦，月份已在前缀里时去掉「每月」。
            dayPart = String(dayPart.dropFirst(2))
            if dayPart.hasPrefix(" ") { dayPart.removeFirst() }
            monthPrefix = "\(Self.compressRanges(months)) 月 "
        }

        let body: String
        if dayPart.isEmpty || dayPart == "每天" {
            if clock == "每分钟" || clock == "每秒" || clock.hasPrefix("每分钟的第") {
                body = clock
            } else if hours.count == 24 && seconds == [0] && minutes.count != 60 {
                body = clock
            } else {
                body = "每天 " + clock
            }
        } else {
            body = "\(dayPart) \(clock)"
        }
        return monthPrefix + body + yearSuffix
    }

    var fieldRows: [[String]] {
        if dialect == .unix {
            return [
                ["分钟", minuteRaw, minuteMeaning],
                ["小时", hourRaw, hourMeaning],
                ["日", dayOfMonthRaw, dayOfMonthMeaning],
                ["月", monthRaw, monthMeaning],
                ["星期", dayOfWeekRaw, dayOfWeekMeaning]
            ]
        }
        var rows: [[String]] = [
            ["秒", secondRaw, secondMeaning],
            ["分钟", minuteRaw, minuteMeaning],
            ["小时", hourRaw, hourMeaning],
            ["日", dayOfMonthRaw, dayOfMonthMeaning],
            ["月", monthRaw, monthMeaning],
            ["星期", dayOfWeekRaw, dayOfWeekMeaning]
        ]
        if let yearRaw {
            rows.append(["年", yearRaw, yearMeaning])
        }
        return rows
    }

    private var secondMeaning: String {
        seconds.count == 60 ? "每秒" : "第 \(Self.compressRanges(seconds)) 秒"
    }

    private var minuteMeaning: String {
        minutes.count == 60 ? "每分钟" : "第 \(Self.compressRanges(minutes)) 分"
    }

    private var hourMeaning: String {
        hours.count == 24 ? "每小时" : "\(Self.compressRanges(hours)) 时"
    }

    private var dayOfMonthMeaning: String {
        if dialect == .quartz {
            if dayOfMonthRaw == "?" { return "不限（由星期决定）" }
            switch domRule {
            case .list(let days):
                if days.count == 31 { return "每天" }
                return "每月 \(Self.compressRanges(days)) 日"
            case .lastDay(let offset):
                return offset == 0 ? "每月最后一天" : "每月最后一天前 \(offset) 天"
            case .lastWeekday:
                return "每月最后一个工作日（周一至周五）"
            case .nearestWeekday(let day):
                return "每月 \(day) 日最近的工作日"
            }
        }
        if lastDayOfMonth && daysOfMonth.isEmpty { return "每月最后一天" }
        if lastDayOfMonth && (daysOfMonth.count == 31 || domStar) { return "每月最后一天" }
        if lastDayOfMonth { return "每月 \(Self.compressRanges(daysOfMonth)) 日及最后一天" }
        if domStar && daysOfMonth.count == 31 { return "每天" }
        return "每月 \(Self.compressRanges(daysOfMonth)) 日"
    }

    private var dayOfWeekMeaning: String {
        if dialect == .quartz {
            if dayOfWeekRaw == "?" { return "不限（由日决定）" }
            switch dowRule {
            case .list(let days):
                if days.count == 7 { return "每天" }
                return Self.weekdayText(days)
            case .last(let target):
                return "每月最后一个\(Self.weekdayName(target))"
            case .nth(let target, let count):
                return "每月第 \(count) 个\(Self.weekdayName(target))"
            }
        }
        if dowStar && daysOfWeek.count == 7 { return "每天" }
        return Self.weekdayText(daysOfWeek)
    }

    private var monthMeaning: String {
        months.count == 12 ? "每月" : "\(Self.compressRanges(months)) 月"
    }

    private var yearMeaning: String {
        guard let years, !years.isEmpty else { return "每年" }
        return "\(Self.compressRanges(years)) 年"
    }

    private var clockText: String {
        let secsAll = seconds.count == 60
        let minsAll = minutes.count == 60
        let hoursAll = hours.count == 24
        let zeroSeconds = seconds == [0]

        if zeroSeconds {
            if minsAll && hoursAll { return "每分钟" }
            if hoursAll { return "每小时第 \(Self.compressRanges(minutes)) 分" }
            if minsAll { return "\(Self.compressRanges(hours)) 点每分钟" }
            if hours.count * minutes.count <= 8 {
                var times: [String] = []
                for hour in hours {
                    for minute in minutes {
                        times.append(String(format: "%02d:%02d", hour, minute))
                    }
                }
                return times.joined(separator: "、")
            }
            return "\(Self.compressRanges(hours)) 点的第 \(Self.compressRanges(minutes)) 分"
        }

        if secsAll && minsAll && hoursAll { return "每秒" }
        if hoursAll && minsAll { return "每分钟的第 \(Self.compressRanges(seconds)) 秒" }
        if hoursAll {
            if secsAll { return "每小时第 \(Self.compressRanges(minutes)) 分的每秒" }
            return "每小时第 \(Self.compressRanges(minutes)) 分第 \(Self.compressRanges(seconds)) 秒"
        }
        if hours.count * minutes.count * seconds.count <= 8 {
            var times: [String] = []
            for hour in hours {
                for minute in minutes {
                    for second in seconds {
                        times.append(String(format: "%02d:%02d:%02d", hour, minute, second))
                    }
                }
            }
            return times.joined(separator: "、")
        }
        if minsAll && secsAll { return "\(Self.compressRanges(hours)) 点内每秒" }
        if secsAll { return "\(Self.compressRanges(hours)) 点的第 \(Self.compressRanges(minutes)) 分每秒" }
        if minsAll { return "\(Self.compressRanges(hours)) 点内每分钟的第 \(Self.compressRanges(seconds)) 秒" }
        return "\(Self.compressRanges(hours)) 点的第 \(Self.compressRanges(minutes)) 分第 \(Self.compressRanges(seconds)) 秒"
    }

    private var dayPartText: String {
        if dialect == .quartz {
            if dayOfMonthRaw == "?" {
                switch dowRule {
                case .list(let days):
                    if days.count == 7 { return "每天" }
                    return "每" + Self.weekdayText(days)
                case .last(let target):
                    return "每月最后一个\(Self.weekdayName(target))"
                case .nth(let target, let count):
                    return "每月第 \(count) 个\(Self.weekdayName(target))"
                }
            }
            switch domRule {
            case .list(let days):
                if days.count == 31 { return "每天" }
                return "每月 \(Self.compressRanges(days)) 日"
            case .lastDay(let offset):
                return offset == 0 ? "每月最后一天" : "每月最后一天前 \(offset) 天"
            case .lastWeekday:
                return "每月最后一个工作日"
            case .nearestWeekday(let day):
                return "每月 \(day) 日最近的工作日"
            }
        }

        let domAll = domStar && daysOfMonth.count == 31 && !lastDayOfMonth
        let dowAll = dowStar && daysOfWeek.count == 7
        if domAll && dowAll { return "" }
        if dowAll { return dayOfMonthPhrase }
        if domAll { return "每" + Self.weekdayText(daysOfWeek) }
        return "\(dayOfMonthPhrase)或每\(Self.weekdayText(daysOfWeek))"
    }

    private var dayOfMonthPhrase: String {
        if lastDayOfMonth && daysOfMonth.isEmpty { return "每月最后一天" }
        if lastDayOfMonth && (daysOfMonth.count == 31 || domStar) { return "每月最后一天" }
        if lastDayOfMonth { return "每月 \(Self.compressRanges(daysOfMonth)) 日及最后一天" }
        if domStar && daysOfMonth.count == 31 { return "每天" }
        return "每月 \(Self.compressRanges(daysOfMonth)) 日"
    }

    private static func weekdayName(_ day: Int) -> String {
        let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        return names[max(0, min(6, day))]
    }

    private static func weekdayText(_ days: [Int]) -> String {
        // 显示顺序按周一开头、周日放最后；连续 3 天以上压成「周一至周五」。
        let ordered = days.sorted { displayRank($0) < displayRank($1) }
        guard !ordered.isEmpty else { return "" }
        var parts: [String] = []
        var start = ordered[0]
        var previous = ordered[0]
        func flush() {
            if start == previous {
                parts.append(weekdayName(start))
            } else if previous - start == 1 {
                parts.append(weekdayName(start) + "、" + weekdayName(previous))
            } else {
                parts.append(weekdayName(start) + "至" + weekdayName(previous))
            }
        }
        for day in ordered.dropFirst() {
            if day == previous + 1 {
                previous = day
                continue
            }
            flush()
            start = day
            previous = day
        }
        flush()
        return parts.joined(separator: "、")
    }

    private static func displayRank(_ day: Int) -> Int {
        day == 0 ? 7 : day
    }

    /// 把有序整数压缩成 `0、15、30` / `1-5` 这种紧凑写法。
    static func compressRanges(_ values: [Int]) -> String {
        let sorted = Array(Set(values)).sorted()
        guard !sorted.isEmpty else { return "" }
        var parts: [String] = []
        var start = sorted[0]
        var previous = sorted[0]
        func flush() {
            if start == previous {
                parts.append("\(start)")
            } else if previous - start == 1 {
                parts.append("\(start)、\(previous)")
            } else {
                parts.append("\(start)-\(previous)")
            }
        }
        for value in sorted.dropFirst() {
            if value == previous + 1 {
                previous = value
                continue
            }
            flush()
            start = value
            previous = value
        }
        flush()
        return parts.joined(separator: "、")
    }
}
