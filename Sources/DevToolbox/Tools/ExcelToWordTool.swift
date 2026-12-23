import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Excel（xlsx）转 Word（docx）。
///
/// 交互刻意做成「先看再导」：拖进文件后先在界面上预览解析出的表，
/// 确认行列和日期都对，再点导出。直接一键生成的话，一旦解析错了
/// （比如漏了日期样式、把合并单元格拆开），打开 Word 才发现就太晚了。
struct ExcelToWordTool: View {
    /// 预览最多渲染多少行。xlsx 动辄几万行，全量塞进 SwiftUI 表格会卡死；
    /// 导出的 docx 仍是完整数据，预览只是抽样。
    private static let previewRowLimit = 50

    @State private var fileName: String?
    @State private var sheets: [SheetTable] = []
    @State private var activeSheet = 0
    @State private var loadError: String?
    @State private var exportNote: String?

    @State private var title = ""
    @State private var includeSheetTitles = true
    @State private var boldHeaderRow = true
    @State private var landscape = true

    nonisolated(unsafe) private static var demoSeedCount = 0

    /// 拖入或选择文件时接受 xlsx。老的 .xls（二进制 BIFF）不是 zip，
    /// 这里会明确报错而不是给出乱码。
    private var allowedTypes: [UTType] {
        var types: [UTType] = []
        if let xlsx = UTType(filenameExtension: "xlsx") {
            types.append(xlsx)
        }
        if let zip = UTType(filenameExtension: "zip") {
            types.append(zip)
        }
        return types.isEmpty ? [.data] : types
    }

    private var totalRows: Int {
        sheets.reduce(0) { $0 + $1.rowCount }
    }

    private var activeTable: SheetTable? {
        sheets.indices.contains(activeSheet) ? sheets[activeSheet] : nil
    }

    // MARK: - Body

    var body: some View {
        ToolScaffold {
            VStack(alignment: .leading, spacing: Theme.gap) {
                if let loadError {
                    InlineError(message: loadError)
                } else if let exportNote {
                    InlineNote(message: exportNote)
                }

                if sheets.isEmpty {
                    dropCard
                } else {
                    summaryCard
                    previewCard
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } controls: {
            OptionBar {
                ActionButton(
                    symbol: "doc.badge.arrow.up",
                    title: "选择 Excel",
                    style: .prominent,
                    help: "选择或拖入 .xlsx 文件"
                ) {
                    pickFile()
                }

                if !sheets.isEmpty {
                    ActionButton(symbol: "arrow.right.doc.on.clipboard", title: "导出 Word", help: "把解析结果写成 .docx") {
                        exportWord()
                    }
                    ActionButton(symbol: "xmark", title: "清除") {
                        clear()
                    }
                }

                Divider().frame(height: 26)

                TextField("文档标题（可选）", text: $title)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .frame(width: 180)

                Toggle("横向", isOn: $landscape).toggleStyle(.checkbox)
                Toggle("表名", isOn: $includeSheetTitles)
                    .toggleStyle(.checkbox)
                    .help("每张表前加工作表名做小标题")
                Toggle("表头加粗", isOn: $boldHeaderRow).toggleStyle(.checkbox)

                Spacer(minLength: 0)

                if !sheets.isEmpty {
                    Text("\(sheets.count) 张表 · \(totalRows) 行")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }
            }
        }
        .onAppear(perform: seedIfNeeded)
    }

    // MARK: - 未载入

    private var dropCard: some View {
        PaneBox("Excel 文件") {
            VStack(spacing: 12) {
                FileDropZone(
                    prompt: "把 .xlsx 拖进来，或点击选择",
                    allowedTypes: allowedTypes
                ) { url in
                    load(url)
                }
                .frame(maxHeight: 160)

                Text("读出每张工作表的值（公式取缓存结果、日期按样式还原），逐表写成 Word 表格。老的 .xls 格式不支持。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            .padding(.vertical, 8)
        }
    }

    // MARK: - 概要

    private var summaryCard: some View {
        PaneBox(
            "已载入",
            headerAccessory: AnyView(
                Text("\(fileName ?? "未命名")")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 380, alignment: .trailing)
            ),
            fitsContent: true
        ) {
            HStack(spacing: 14) {
                summaryStat("工作表", "\(sheets.count)")
                summaryStat("总行数", "\(totalRows)")
                summaryStat("最多列", "\(sheets.map(\.columnCount).max() ?? 0)")
                summaryStat("合并区", "\(sheets.reduce(0) { $0 + $1.merges.count })")
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
        }
    }

    private func summaryStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.system(size: 15, weight: .semibold, design: .monospaced))
                .foregroundStyle(.primary)
        }
    }

    // MARK: - 预览

    private var previewCard: some View {
        PaneBox(
            "预览",
            headerAccessory: AnyView(
                HStack(spacing: 6) {
                    if sheets.count > 1 {
                        Picker("", selection: $activeSheet) {
                            ForEach(sheets.indices, id: \.self) { index in
                                Text(sheets[index].name.isEmpty ? "Sheet\(index + 1)" : sheets[index].name)
                                    .tag(index)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(width: 170)
                    }
                    if let table = activeTable {
                        CopyButton(
                            value: tsv(table, limit: table.rows.count),
                            help: "复制整张表为 TSV",
                            title: "复制 TSV"
                        )
                    }
                }
            )
        ) {
            if let table = activeTable, !table.rows.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ResultTable(
                        headers: table.rows.first ?? [],
                        rows: Array(table.rows.dropFirst().prefix(Self.previewRowLimit)),
                        embedded: true,
                        emptyMessage: "这张表没有数据",
                        fillHeight: true
                    )

                    if table.rowCount > Self.previewRowLimit + 1 {
                        Text("预览只显示前 \(Self.previewRowLimit) 行，导出时写入全部 \(table.rowCount) 行。")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .padding(.bottom, 4)
                    }
                }
            } else {
                Text("这张表是空的")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
    }

    // MARK: - 动作

    private func pickFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = allowedTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            load(url)
        }
    }

    private func load(_ url: URL) {
        loadError = nil
        exportNote = nil

        // 读文件放后台：几十 MB 的 xlsx 解压加解析会明显卡住主线程。
        Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) { () -> Result<[SheetTable], Error> in
                do {
                    let data = try Data(contentsOf: url)
                    return .success(try XLSXReader.read(data))
                } catch {
                    return .failure(error)
                }
            }.value

            switch result {
            case .success(let tables):
                sheets = tables
                activeSheet = 0
                fileName = url.lastPathComponent
                if title.isEmpty {
                    title = url.deletingPathExtension().lastPathComponent
                }
            case .failure(let error):
                sheets = []
                fileName = nil
                loadError = "\(error)"
            }
        }
    }

    private func clear() {
        sheets = []
        fileName = nil
        activeSheet = 0
        loadError = nil
        exportNote = nil
    }

    private func exportWord() {
        guard !sheets.isEmpty else { return }

        let options = DocxWriter.Options(
            title: title,
            includeSheetTitles: includeSheetTitles,
            boldHeaderRow: boldHeaderRow,
            landscape: landscape
        )
        let data = DocxWriter.build(sheets: sheets, options: options)

        let panel = NSSavePanel()
        let base = (fileName as NSString?)?.deletingPathExtension ?? "表格"
        panel.nameFieldStringValue = "\(base).docx"
        if let docx = UTType(filenameExtension: "docx") {
            panel.allowedContentTypes = [docx]
        }
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url)
                Task { @MainActor in
                    exportNote = "已导出 \(url.lastPathComponent)（\(sheets.count) 张表，\(totalRows) 行）"
                }
            } catch {
                Task { @MainActor in
                    loadError = "写入失败：\(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: - 辅助

    /// 供复制与自测使用：整张表按 TSV 拼接，制表符与换行会被替换掉，
    /// 否则粘到 Excel 里会错列。
    static func tsv(_ table: SheetTable, limit: Int) -> String {
        table.rows.prefix(limit).map { row in
            row.map { cell in
                cell
                    .replacingOccurrences(of: "\t", with: " ")
                    .replacingOccurrences(of: "\n", with: " ")
            }
            .joined(separator: "\t")
        }
        .joined(separator: "\n")
    }

    private func tsv(_ table: SheetTable, limit: Int) -> String {
        Self.tsv(table, limit: limit)
    }

    // MARK: - 截图种子

    /// 没有真文件可拖时，用 `DEVTOYS_E2W_DEMO=1` 填一张示例表，
    /// 这样截图能覆盖「已载入 + 预览」状态。
    private func seedIfNeeded() {
        let env = ProcessInfo.processInfo.environment
        guard env["DEVTOYS_E2W_DEMO"] == "1", sheets.isEmpty else { return }
        guard Self.demoSeedCount == 0 else { return }
        Self.demoSeedCount += 1

        let sample = SheetTable(
            name: "销售明细",
            rows: [
                ["订单号", "客户", "金额", "日期", "状态"],
                ["SO-1001", "华东贸易", "12800", "2026-11-03", "已发货"],
                ["SO-1002", "南方电子", "9600", "2026-11-07", "待付款"],
                ["SO-1003", "北方机械", "23400", "2026-11-12", "已完成"],
                ["SO-1004", "西部物流", "4500", "2026-11-18", "已取消"]
            ],
            merges: []
        )
        sheets = [sample]
        fileName = "销售明细.xlsx"
        title = "销售明细"
    }
}

/// 成功类提示。与 `InlineError` 同一套视觉，只换颜色和图标。
struct InlineNote: View {
    let message: String
    var tint: Color = .green

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.system(size: 11.5))
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}
