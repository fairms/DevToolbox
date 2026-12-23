import SwiftUI

/// 雪花 ID 生成 / 解析 / 续写。
///
/// 没并进 UUID 页：那页是纯批量随机生成，而这里要按位拆解、并支持从
/// 已有 ID 往下续号，两种语义混在一个页签里会互相干扰。
struct SnowflakeToolView: View {
    private enum Mode: String, CaseIterable {
        case generate = "生成"
        case decode = "解析 / 续写"
    }

    private enum EpochPreset: String, CaseIterable {
        case hutool = "Hutool / Twitter"
        case unix = "Unix 纪元"
        case custom = "自定义"
    }

    /// 批量上限。与 UUID 页同量级：一个 `NSTextView` 装得下，再高首次
    /// 排版会明显停顿。
    static let countRange = 1...100_000

    static var launchCount: Int? {
        guard let raw = ProcessInfo.processInfo.environment["DEVTOYS_SNOWFLAKE_COUNT"],
              let value = Int(raw) else { return nil }
        return value
    }

    @State private var mode: Mode = .generate

    // 生成
    @State private var workerId = 0
    @State private var datacenterId = 0
    @State private var count: Int
    @State private var epochPreset: EpochPreset = .hutool
    @State private var customEpoch = ""
    @State private var text = ""
    @State private var revision = 0
    @State private var selection = ""
    @State private var totalLines = 0
    @State private var isGenerating = false

    // 解析 / 续写
    @State private var baseInput = ""
    @State private var continueCount = 10
    @State private var randomGap = false
    @State private var gapMin = 1
    @State private var gapMax = 10
    @State private var continuationText = ""
    @State private var continuationRevision = 0
    @State private var continuationNote: String?

    @State private var debounceTask: Task<Void, Never>?
    @State private var genTask: Task<Void, Never>?

    nonisolated(unsafe) private static var demoSeedCount = 0

    init(count: Int? = nil) {
        let initial = count ?? Self.launchCount ?? 10
        _count = State(
            initialValue: min(max(initial, Self.countRange.lowerBound), Self.countRange.upperBound)
        )
    }

    // MARK: 配置

    private var epoch: Int64 {
        switch epochPreset {
        case .hutool: return SnowflakeLayout.hutoolEpoch
        case .unix: return SnowflakeLayout.unixEpoch
        case .custom: return Int64(customEpoch.trimmingCharacters(in: .whitespaces)) ?? SnowflakeLayout.hutoolEpoch
        }
    }

    private var config: SnowflakeConfig {
        SnowflakeConfig(epoch: epoch, workerId: workerId, datacenterId: datacenterId)
    }

    private var selectedLineCount: Int {
        selection.split(separator: "\n", omittingEmptySubsequences: true).count
    }

    private var latestID: String {
        text.split(separator: "\n").last.map(String.init) ?? ""
    }

    // MARK: 截图种子

    private func seedDemoIfNeeded() {
        let env = ProcessInfo.processInfo.environment
        guard Self.demoSeedCount == 0 else { return }
        Self.demoSeedCount += 1

        // 与内容无关的开关必须最先解析，否则不传输入时连页签都切不过去。
        if let raw = env["DEVTOYS_SNOWFLAKE_MODE"] {
            if raw == "decode" || raw == "解析" { mode = .decode }
            if raw == "generate" || raw == "生成" { mode = .generate }
        }
        if let raw = env["DEVTOYS_SNOWFLAKE_WORKER"], let value = Int(raw) { workerId = value }
        if let raw = env["DEVTOYS_SNOWFLAKE_DC"], let value = Int(raw) { datacenterId = value }
        if let raw = env["DEVTOYS_SNOWFLAKE_COUNT"], let value = Int(raw) {
            count = min(max(value, Self.countRange.lowerBound), Self.countRange.upperBound)
        }
        if let raw = env["DEVTOYS_SNOWFLAKE_EPOCH"] {
            if raw == "unix" { epochPreset = .unix }
            if raw == "custom" {
                epochPreset = .custom
                customEpoch = env["DEVTOYS_SNOWFLAKE_CUSTOM_EPOCH"] ?? ""
            }
        }
        if let raw = env["DEVTOYS_SNOWFLAKE_BASE"] { baseInput = raw }
        if let raw = env["DEVTOYS_SNOWFLAKE_NEXT"], let value = Int(raw) { continueCount = value }
        if env["DEVTOYS_SNOWFLAKE_GAP"] == "1" { randomGap = true }
        if let raw = env["DEVTOYS_SNOWFLAKE_GAP_MIN"], let value = Int(raw) { gapMin = value }
        if let raw = env["DEVTOYS_SNOWFLAKE_GAP_MAX"], let value = Int(raw) { gapMax = value }
    }

    // MARK: Body

    var body: some View {
        ToolScaffold {
            if mode == .generate {
                generateBody
            } else {
                decodeBody
            }
        } controls: {
            OptionBar {
                Picker("", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 200)

                if mode == .generate {
                    generateControls
                } else {
                    decodeControls
                }
            }
        }
        .onAppear {
            seedDemoIfNeeded()
            if mode == .generate, text.isEmpty { generate() }
            if mode == .decode, !baseInput.isEmpty { runContinuation() }
        }
        .onChange(of: mode) { _, newValue in
            if newValue == .generate, text.isEmpty { generate() }
        }
        .onChange(of: workerId) { _, _ in regenerateIfIdle() }
        .onChange(of: datacenterId) { _, _ in regenerateIfIdle() }
        .onChange(of: epochPreset) { _, _ in regenerateIfIdle() }
        .onChange(of: count) { _, newValue in
            let clamped = min(max(newValue, Self.countRange.lowerBound), Self.countRange.upperBound)
            if clamped != newValue {
                count = clamped
                return
            }
            scheduleGenerate()
        }
        .onDisappear {
            debounceTask?.cancel()
            genTask?.cancel()
        }
    }

    // MARK: 控件

    @ViewBuilder
    private var generateControls: some View {
        Divider().frame(height: 26)

        labeled("数据中心") {
            HStack(spacing: 4) {
                TextField("", value: $datacenterId, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .multilineTextAlignment(.trailing)
                    .frame(width: 52)
                Stepper("", value: $datacenterId, in: 0...SnowflakeLayout.maxDatacenterId)
                    .labelsHidden()
            }
        }

        labeled("机器号") {
            HStack(spacing: 4) {
                TextField("", value: $workerId, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .multilineTextAlignment(.trailing)
                    .frame(width: 52)
                Stepper("", value: $workerId, in: 0...SnowflakeLayout.maxWorkerId)
                    .labelsHidden()
            }
        }

        labeled("数量") {
            HStack(spacing: 5) {
                TextField("", value: $count, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .multilineTextAlignment(.trailing)
                    .frame(width: 76)
                Stepper("", value: $count, in: Self.countRange)
                    .labelsHidden()
            }
        }

        labeled("纪元") {
            Picker("", selection: $epochPreset) {
                ForEach(EpochPreset.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 168)
        }

        if epochPreset == .custom {
            TextField("毫秒", text: $customEpoch)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .frame(width: 140)
        }

        if isGenerating {
            ProgressView().controlSize(.small)
        }

        Spacer(minLength: 0)
    }

    @ViewBuilder
    private var decodeControls: some View {
        Divider().frame(height: 26)

        labeled("常规纪元") {
            Picker("", selection: $epochPreset) {
                ForEach(EpochPreset.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 168)
        }

        if epochPreset == .custom {
            TextField("毫秒", text: $customEpoch)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .frame(width: 140)
        }

        Spacer(minLength: 0)
    }

    @ViewBuilder
    private func labeled<Control: View>(
        _ title: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            control()
        }
    }

    // MARK: 生成页

    private var generateBody: some View {
        VStack(spacing: Theme.gap) {
            if !latestID.isEmpty {
                PaneBox(
                    "最新一个",
                    headerAccessory: AnyView(
                        HStack(spacing: 8) {
                            Text("第 \(totalLines) 个")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                                .monospacedDigit()
                            CopyButton(value: latestID, help: "复制这个 ID", title: "复制")
                        }
                    ),
                    fitsContent: true
                ) {
                    Text(latestID)
                        .font(.system(size: 17, weight: .semibold, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            PaneBox(
                "雪花 ID(s)",
                headerAccessory: AnyView(actionBar),
                leadingAccessory: AnyView(statusBar)
            ) {
                SelectableTextView(text: text, revision: revision, selection: $selection)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            Text("共 \(totalLines) 行")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .monospacedDigit()

            if selectedLineCount > 0 {
                Text("已选 \(selectedLineCount) 行")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }

    private var actionBar: some View {
        HStack(spacing: 6) {
            if selectedLineCount > 0 {
                CopyButton(value: selection, help: "复制选中的行", title: "复制选中")
            }
            ActionButton(symbol: "arrow.clockwise", title: "重新生成") { generate() }
            CopyButton(value: text, help: "复制全部 ID", title: "复制全部")
        }
    }

    // MARK: 解析 / 续写页

    private var decodeBody: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: Theme.gap) {
                inputCard
                if let parts = decodedParts {
                    bitCard(parts)
                    detailCard(parts)
                } else if !baseInput.isEmpty {
                    InlineError(message: "无法解析：需要一个非负整数（支持 0x 十六进制）")
                }
                continuationCard
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var decodedParts: SnowflakeParts? {
        guard let id = Snowflake.parseID(baseInput) else { return nil }
        return Snowflake.decode(id, config: config)
    }

    private var inputCard: some View {
        PaneBox(
            "已有 ID",
            headerAccessory: AnyView(
                HStack(spacing: 6) {
                    ActionButton(symbol: "doc.on.clipboard", title: "粘贴", help: "从剪贴板粘贴") {
                        if let value = NSPasteboard.general.string(forType: .string) {
                            baseInput = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }
                    ActionButton(symbol: "xmark", title: "清空", help: "清空 ID 与续写结果") {
                        baseInput = ""
                        continuationText = ""
                        continuationNote = nil
                    }
                }
            ),
            fitsContent: true
        ) {
            TextField("粘贴一个雪花 ID，例如 1796702217000000000", text: $baseInput)
                .textFieldStyle(.plain)
                .font(.system(size: 15, design: .monospaced))
                .padding(.vertical, 9)
        }
    }

    /// 只读位段条：41 / 5 / 5 / 12 按宽度比例铺开，各段一色。
    private func bitCard(_ parts: SnowflakeParts) -> some View {
        PaneBox("位布局", fitsContent: true) {
            VStack(alignment: .leading, spacing: 8) {
                SnowflakeBitBar(parts: parts)
                    .padding(.vertical, 6)

                Text("0 | 41 位毫秒（相对纪元）| 5 位数据中心 | 5 位机器号 | 12 位序列号")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func detailCard(_ parts: SnowflakeParts) -> some View {
        PaneBox("拆解", fitsContent: true) {
            VStack(spacing: 0) {
                detailRow("十进制", "\(Snowflake.parseID(baseInput) ?? 0)", copyable: true)
                detailRow("时间", Self.dateFormatter.string(from: parts.date), copyable: true)
                detailRow("相对纪元", "\(parts.relativeMs) ms", copyable: false)
                detailRow("数据中心 / 机器号", "\(parts.datacenterId) / \(parts.workerId)", copyable: true)
                detailRow("序列号", "\(parts.sequence)", copyable: false)
                detailRow("纪元", "\(parts.epoch)", copyable: true)
            }
        }
    }

    private func detailRow(_ label: String, _ value: String, copyable: Bool) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 128, alignment: .leading)
            Text(value)
                .font(.system(size: 11.5, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            if copyable {
                PaneButton(symbol: "doc.on.doc", help: "复制") {
                    copyToPasteboard(value)
                }
            }
        }
        .padding(.vertical, 5)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.hairline).frame(height: 1)
        }
    }

    private var continuationCard: some View {
        PaneBox(
            "在此 ID 之后续写",
            headerAccessory: AnyView(
                HStack(spacing: 6) {
                    CopyButton(value: continuationText, help: "复制续写结果", title: "复制")
                    ActionButton(symbol: "arrow.right.to.line", title: "续写", style: .prominent) {
                        runContinuation()
                    }
                }
            ),
            leadingAccessory: continuationNote.map { note in
                AnyView(
                    Text(note)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                )
            }
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("数量")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("", value: $continueCount, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .frame(width: 70)
                    Stepper("", value: $continueCount, in: 1...10_000)
                        .labelsHidden()

                    Divider().frame(height: 18)

                    Toggle("随机间隔", isOn: $randomGap).toggleStyle(.checkbox)

                    if randomGap {
                        TextField("", value: $gapMin, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .multilineTextAlignment(.trailing)
                            .frame(width: 52)
                        Text("–")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                        TextField("", value: $gapMax, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .multilineTextAlignment(.trailing)
                            .frame(width: 52)
                        Text("ms")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }

                    Spacer(minLength: 0)

                    Text(randomGap ? "从当前时间起，每个 ID 间隔随机毫秒" : "从当前时间起，同毫秒序列递增")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }

                if continuationText.isEmpty {
                    Text("填好上方 ID 后点「续写」，结果会出现在这里")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 14)
                } else {
                    SelectableTextView(
                        text: continuationText,
                        revision: continuationRevision,
                        selection: .constant(""),
                        fontSize: 12
                    )
                    .frame(height: 220)
                }
            }
        }
    }

    // MARK: 行为

    private func regenerateIfIdle() {
        guard mode == .generate else { return }
        scheduleGenerate()
    }

    private func scheduleGenerate() {
        debounceTask?.cancel()
        debounceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            generate()
        }
    }

    private func generate() {
        genTask?.cancel()

        let requested = min(max(count, Self.countRange.lowerBound), Self.countRange.upperBound)
        if count != requested { count = requested }

        let config = self.config
        guard config.isValid else {
            text = "数据中心需在 0–31、机器号需在 0–31"
            totalLines = 0
            revision &+= 1
            return
        }

        isGenerating = true
        selection = ""

        genTask = Task { @MainActor in
            let built = await Task.detached(priority: .userInitiated) {
                Snowflake.generate(config: config, count: requested)
                    .map(String.init)
                    .joined(separator: "\n")
            }.value

            guard !Task.isCancelled else { return }

            text = built
            totalLines = requested
            revision &+= 1
            isGenerating = false
        }
    }

    private func runContinuation() {
        guard let id = Snowflake.parseID(baseInput) else {
            continuationText = ""
            continuationNote = nil
            return
        }
        // 间隔范围要容忍用户填反（10–2）或填 0：下限强制 ≥1，上限抬到不低于下限。
        let gapRange: ClosedRange<Int>? = randomGap
            ? max(1, gapMin)...max(max(1, gapMin), gapMax)
            : nil

        guard let result = Snowflake.continueAfter(
            id,
            count: continueCount,
            config: config,
            randomGapMs: gapRange
        ) else {
            continuationText = ""
            continuationNote = "续写失败：数量需大于 0，且时间不得超出 41 位范围"
            return
        }

        continuationText = result.ids.map(String.init).joined(separator: "\n")
        continuationRevision &+= 1

        let start = Self.dateFormatter.string(
            from: Date(timeIntervalSince1970: Double(result.startTimestampMs) / 1000)
        )
        let span = result.endTimestampMs - result.startTimestampMs
        let gapNote = randomGap ? "随机间隔 \(gapRange!.lowerBound)–\(gapRange!.upperBound) ms" : "连续发号"
        continuationNote = "起点 \(start) · \(gapNote) · 跨度 \(span) ms"
    }

    // MARK: 格式化

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        formatter.locale = Locale(identifier: "zh_CN")
        return formatter
    }()
}

/// 只读位段条。四段按理论宽度（41/5/5/12）分配，与真实位权成比例，
/// 比等分四块更容易看出时间戳占了绝大多数位。
private struct SnowflakeBitBar: View {
    let parts: SnowflakeParts

    private var segments: [(label: String, value: String, bits: Int, color: Color)] {
        [
            ("时间戳", "\(parts.relativeMs)", 41, Color.accentColor),
            ("数据中心", "\(parts.datacenterId)", 5, Color(nsColor: .systemGreen)),
            ("机器号", "\(parts.workerId)", 5, Color(nsColor: .systemOrange)),
            ("序列", "\(parts.sequence)", 12, Color(nsColor: .systemPurple))
        ]
    }

    var body: some View {
        GeometryReader { geometry in
            let total = CGFloat(segments.reduce(0) { $0 + $1.bits })
            let gap: CGFloat = 3
            let available = geometry.size.width - gap * CGFloat(segments.count - 1)

            HStack(spacing: gap) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    let width = available * CGFloat(segment.bits) / total
                    VStack(spacing: 4) {
                        Text(segment.label)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Text(segment.value)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(segment.color)
                            )
                        Text("\(segment.bits)")
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(width: max(width, 0))
                }
            }
        }
        .frame(height: 62)
    }
}
