import SwiftUI
import AppKit

/// CRON 表达式解析 + 可视化生成。
struct CronToolView: View {
    private enum BuilderKind: String, CaseIterable, Identifiable {
        case everyMinute = "每分钟"
        case everyNMinutes = "每 N 分钟"
        case hourly = "每小时"
        case daily = "每天"
        case weekly = "每周"
        case monthly = "每月"

        var id: String { rawValue }
    }

    private static let presets: [(name: String, expr: String)] = [
        ("每分钟", "* * * * *"),
        ("每 5 分钟", "*/5 * * * *"),
        ("每 15 分钟", "*/15 * * * *"),
        ("每小时", "0 * * * *"),
        ("每天 0 点", "0 0 * * *"),
        ("每天 9 点", "0 9 * * *"),
        ("工作日 9 点", "0 9 * * 1-5"),
        ("每周一 0 点", "0 0 * * 1"),
        ("每月 1 日", "0 0 1 * *"),
        ("Q 每天 12 点", "0 0 12 * * ?"),
        ("Q 工作日 9 点", "0 0 9 ? * MON-FRI"),
        ("Q 每 10 秒", "*/10 * * * * ?"),
        ("Q 月末 23 点", "0 0 23 L * ?"),
        ("Q 末工作日", "0 0 18 LW * ?"),
        ("Q 第2个周五", "0 0 10 ? * FRI#2")
    ]

    private static let customPresetTag = "__custom__"
    private static let weekdayNames = ["日", "一", "二", "三", "四", "五", "六"]

    @State private var expression = "*/15 9-17 * * 1-5"
    @State private var parsed: CronExpression?
    @State private var parseError: String?
    @State private var runs: [Date] = []

    // 可视化生成器的状态
    @State private var builderKind: BuilderKind = .daily
    @State private var outputDialect: CronDialect = .unix
    @State private var interval = 15
    @State private var builderHour = 9
    @State private var builderMinute = 0
    @State private var builderWeekdays: Set<Int> = [1]
    @State private var builderDay = 1

    // MARK: - Body

    var body: some View {
        ToolScaffold {
            HStack(alignment: .top, spacing: Theme.gap) {
                parseColumn
                builderColumn
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } controls: {
            OptionBar {
                Text("表达式")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("Unix 5 字段 / Quartz 6-7 字段", text: $expression)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(width: 220)

                Picker("", selection: presetBinding) {
                    Text("常用模板").tag(Self.customPresetTag)
                    ForEach(Self.presets, id: \.expr) { preset in
                        Text(preset.name).tag(preset.expr)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 132)

                Divider().frame(height: 26)

                StatChip(label: "语法", value: parsed?.dialect.rawValue ?? "—")
                if let parsed, parsed.includesSeconds {
                    StatChip(label: "精度", value: "秒")
                }

                if let parsed {
                    Text(parsed.summary)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if let parseError {
                    Text(parseError)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                } else {
                    Text("Unix 5 字段：分 时 日 月 周 · Quartz 6-7 字段：秒 分 时 日 月 周 [年]")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .onAppear(perform: seedIfNeeded)
        .onChange(of: expression) { _, _ in reparse() }
    }

    private var presetBinding: Binding<String> {
        Binding(
            get: {
                Self.presets.first { $0.expr == expression }?.expr ?? Self.customPresetTag
            },
            set: { newValue in
                if newValue != Self.customPresetTag {
                    expression = newValue
                }
            }
        )
    }

    // MARK: - 解析列

    private var parseColumn: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            if let parseError {
                InlineError(message: parseError)
            }

            PaneBox(
                "字段解析",
                headerAccessory: AnyView(
                    CopyButton(
                        value: parsed.map { "\($0.source) → \($0.summary)" } ?? "",
                        help: "复制表达式与中文说明",
                        title: "复制说明"
                    )
                ),
                fitsContent: true
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    if let parsed {
                        Text(parsed.summary)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                            .padding(.top, 6)
                            .padding(.horizontal, 2)
                    } else {
                        Text("输入 cron 表达式后显示中文说明")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                            .padding(.top, 6)
                            .padding(.horizontal, 2)
                    }
                    ResultTable(
                        headers: ["字段", "表达式", "含义"],
                        rows: parsed?.fieldRows ?? [],
                        embedded: true,
                        emptyMessage: "Unix：分 时 日 月 周 · Quartz：秒 分 时 日 月 周 [年]",
                        fullText: true
                    )
                    .padding(.bottom, 6)
                }
            }

            PaneBox(
                "下次触发",
                headerAccessory: AnyView(
                    CopyButton(
                        value: runRows.map { $0[1] }.joined(separator: "\n"),
                        help: "复制下次触发时间",
                        title: "复制时间"
                    )
                )
            ) {
                ScrollView {
                    ResultTable(
                        headers: ["#", "触发时间", "距今"],
                        rows: runRows,
                        embedded: true,
                        emptyMessage: "表达式合法后显示接下来的 8 次触发时间",
                        showHeaders: true,
                        fullText: true
                    )
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var runRows: [[String]] {
        let now = Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = (parsed?.includesSeconds ?? false)
            ? "yyyy-MM-dd HH:mm:ss EEE"
            : "yyyy-MM-dd HH:mm EEE"
        return runs.enumerated().map { index, date in
            ["\(index + 1)", formatter.string(from: date), Self.relativeText(from: now, to: date)]
        }
    }

    static func relativeText(from now: Date, to date: Date) -> String {
        let seconds = max(0, date.timeIntervalSince(now))
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "不到 1 分钟" }
        if minutes < 60 { return "\(minutes) 分钟后" }
        let hours = minutes / 60
        if hours < 24 {
            let m = minutes % 60
            return m == 0 ? "\(hours) 小时后" : "\(hours) 小时 \(m) 分钟后"
        }
        let days = hours / 24
        let h = hours % 24
        return h == 0 ? "\(days) 天后" : "\(days) 天 \(h) 小时后"
    }

    // MARK: - 生成列

    private var builderColumn: some View {
        PaneBox(
            "可视化生成",
            headerAccessory: AnyView(
                HStack(spacing: 6) {
                    CopyButton(value: generatedExpression, help: "复制生成的表达式", title: "复制")
                    ActionButton(symbol: "arrow.down.left", title: "填入解析", help: "把生成的表达式填入上方解析框") {
                        expression = generatedExpression
                    }
                }
            )
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 6) {
                        Text("输出")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                        ChipToggle(title: "Unix 5 字段", isSelected: outputDialect == .unix) {
                            outputDialect = .unix
                        }
                        ChipToggle(title: "Quartz 6 字段", isSelected: outputDialect == .quartz) {
                            outputDialect = .quartz
                        }
                    }

                    FlowLayout(spacing: 4, lineSpacing: 4) {
                        ForEach(BuilderKind.allCases) { kind in
                            ChipToggle(title: kind.rawValue, isSelected: builderKind == kind) {
                                builderKind = kind
                            }
                        }
                    }

                    builderControls

                    generatedPreview

                    hourStrip
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var builderControls: some View {
        switch builderKind {
        case .everyMinute:
            Text("每分钟触发一次，等价于 * * * * *")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)

        case .everyNMinutes:
            HStack(spacing: 6) {
                Text("每").font(.system(size: 12))
                numberStepper(value: $interval, range: 1...59, width: 54)
                Text("分钟执行一次").font(.system(size: 12))
            }

        case .hourly:
            HStack(spacing: 6) {
                Text("每小时的第").font(.system(size: 12))
                numberStepper(value: $builderMinute, range: 0...59, width: 54)
                Text("分").font(.system(size: 12))
            }

        case .daily:
            HStack(spacing: 6) {
                Text("每天").font(.system(size: 12))
                numberStepper(value: $builderHour, range: 0...23, width: 50)
                Text("时").font(.system(size: 12))
                numberStepper(value: $builderMinute, range: 0...59, width: 50)
                Text("分").font(.system(size: 12))
            }

        case .weekly:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(0..<7, id: \.self) { day in
                        ChipToggle(
                            title: Self.weekdayNames[day],
                            isSelected: builderWeekdays.contains(day)
                        ) {
                            if builderWeekdays.contains(day) {
                                builderWeekdays.remove(day)
                            } else {
                                builderWeekdays.insert(day)
                            }
                        }
                    }
                }
                HStack(spacing: 6) {
                    Text("时间").font(.system(size: 12))
                    numberStepper(value: $builderHour, range: 0...23, width: 50)
                    Text("时").font(.system(size: 12))
                    numberStepper(value: $builderMinute, range: 0...59, width: 50)
                    Text("分").font(.system(size: 12))
                }
            }

        case .monthly:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("每月").font(.system(size: 12))
                    numberStepper(value: $builderDay, range: 1...31, width: 50)
                    Text("日").font(.system(size: 12))
                }
                HStack(spacing: 6) {
                    Text("时间").font(.system(size: 12))
                    numberStepper(value: $builderHour, range: 0...23, width: 50)
                    Text("时").font(.system(size: 12))
                    numberStepper(value: $builderMinute, range: 0...59, width: 50)
                    Text("分").font(.system(size: 12))
                }
            }
        }
    }

    private func numberStepper(
        value: Binding<Int>,
        range: ClosedRange<Int>,
        width: CGFloat
    ) -> some View {
        HStack(spacing: 3) {
            TextField("", value: value, format: .number)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .frame(width: width)
            Stepper("", value: value, in: range)
                .labelsHidden()
        }
    }

    private var generatedExpression: String {
        let minute = min(max(builderMinute, 0), 59)
        let hour = min(max(builderHour, 0), 23)

        if outputDialect == .quartz {
            switch builderKind {
            case .everyMinute:
                return "0 * * * * ?"
            case .everyNMinutes:
                let n = min(max(interval, 1), 59)
                return "0 */\(n) * * * ?"
            case .hourly:
                return "0 \(minute) * * * ?"
            case .daily:
                return "0 \(minute) \(hour) * * ?"
            case .weekly:
                // 内部 0 = 周日 … 6 = 周六；Quartz 1 = 周日 … 7 = 周六。
                let days = builderWeekdays
                    .sorted { ($0 == 0 ? 7 : $0) < ($1 == 0 ? 7 : $1) }
                    .map { $0 == 0 ? 1 : $0 + 1 }
                    .map(String.init)
                    .joined(separator: ",")
                return "0 \(minute) \(hour) ? * \(days.isEmpty ? "1" : days)"
            case .monthly:
                let day = min(max(builderDay, 1), 31)
                return "0 \(minute) \(hour) \(day) * ?"
            }
        }

        switch builderKind {
        case .everyMinute:
            return "* * * * *"
        case .everyNMinutes:
            let n = min(max(interval, 1), 59)
            return "*/\(n) * * * *"
        case .hourly:
            return "\(minute) * * * *"
        case .daily:
            return "\(minute) \(hour) * * *"
        case .weekly:
            let days = builderWeekdays.sorted().map(String.init).joined(separator: ",")
            return "\(minute) \(hour) * * \(days.isEmpty ? "0" : days)"
        case .monthly:
            let day = min(max(builderDay, 1), 31)
            return "\(minute) \(hour) \(day) * *"
        }
    }

    private var generatedPreview: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("生成的表达式")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(generatedExpression)
                .font(.system(size: 20, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 1)
                )
            if let generated = try? CronExpression.parse(generatedExpression) {
                Text(generated.summary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var hourStrip: some View {
        let generated = try? CronExpression.parse(generatedExpression)
        let activeHours = Set(generated?.hours ?? [])
        let minuteCount = generated?.minutes.count ?? 0
        return VStack(alignment: .leading, spacing: 6) {
            Text("触发时段（一天 24 小时）")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 2) {
                ForEach(0..<24, id: \.self) { hour in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(
                            activeHours.contains(hour)
                                ? Color.accentColor.opacity(minuteCount >= 60 ? 1.0 : 0.78)
                                : Theme.hoverFill
                        )
                        .frame(height: 26)
                        .frame(maxWidth: .infinity)
                        .help("\(hour) 时" + (activeHours.contains(hour) ? "：触发" : "：不触发"))
                }
            }
            HStack(spacing: 0) {
                Text("0")
                Spacer()
                Text("6")
                Spacer()
                Text("12")
                Spacer()
                Text("18")
                Spacer()
                Text("24")
            }
            .font(.system(size: 9))
            .foregroundStyle(.tertiary)
            .monospacedDigit()
        }
    }

    // MARK: - 逻辑

    private func reparse() {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            parsed = nil
            parseError = nil
            runs = []
            return
        }
        do {
            let expr = try CronExpression.parse(trimmed)
            parsed = expr
            parseError = nil
            runs = expr.nextRuns(from: Date(), count: 8)
        } catch {
            parsed = nil
            parseError = "\(error)"
            runs = []
        }
    }

    // MARK: - 截图种子

    private func seedIfNeeded() {
        let env = ProcessInfo.processInfo.environment
        if let seed = env["DEVTOYS_CRON_EXPR"], !seed.isEmpty {
            expression = seed
        }
        if let dialect = env["DEVTOYS_CRON_DIALECT"] {
            outputDialect = dialect.lowercased() == "quartz" ? .quartz : .unix
        }
        reparse()
    }
}
