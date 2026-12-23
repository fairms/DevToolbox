import Foundation

/// 从 xlsx 里读出来的一张表。
struct SheetTable: Equatable {
    var name: String
    /// 规整成矩形的单元格文本。缺失的格子是空串，不是 nil，
    /// 这样写 Word 表格时列数天然对齐。
    var rows: [[String]]
    /// 合并单元格范围，形如 `A1:C1`。Word 里要还原成跨列。
    var merges: [String]

    var columnCount: Int { rows.map(\.count).max() ?? 0 }
    var rowCount: Int { rows.count }
}

enum XLSXError: Error, CustomStringConvertible {
    case invalid(String)

    var description: String {
        switch self {
        case .invalid(let reason): return reason
        }
    }
}

/// 解析 xlsx。
///
/// 只做「把值拿出来」这件事：公式取缓存结果、日期按样式转成文本、
/// 共享字符串按索引还原。不做样式排版——转 Word 时表格用统一边框，
/// 逐个单元格搬字体颜色只会让文档看起来更乱。
enum XLSXReader {
    static func read(_ data: Data) throws -> [SheetTable] {
        // 老的 .xls 是 OLE 复合文档，头是 D0 CF 11 E0 A1 B1 1A E1。
        // 用户往往分不清 xls / xlsx，直接说「不是 zip」等于让他自己猜，
        // 这里明确告诉他要另存为 xlsx。
        let oleHeader: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
        if data.count >= 8, Array(data.prefix(8)) == oleHeader {
            throw XLSXError.invalid("这是旧版 .xls 格式，请在 Excel 里「另存为」.xlsx 后再转换")
        }

        let files: [String: Data]
        do {
            files = try ZipArchive.extract(data)
        } catch {
            throw XLSXError.invalid("\(error)")
        }

        guard files["xl/workbook.xml"] != nil else {
            throw XLSXError.invalid("缺少 xl/workbook.xml，这不像是 xlsx 文件（.xls 旧格式不支持）")
        }

        let sharedStrings = parseSharedStrings(files["xl/sharedStrings.xml"])
        let dateStyles = parseDateStyles(files["xl/styles.xml"])
        let sheets = try parseWorkbook(files)

        var result: [SheetTable] = []
        for sheet in sheets {
            guard let sheetData = files["xl/worksheets/\(sheet.file)"] ?? files[sheet.path] else {
                // 引用的表找不到就跳过，比整份失败更有用。
                continue
            }
            let table = parseSheet(
                sheetData,
                name: sheet.name,
                sharedStrings: sharedStrings,
                dateStyles: dateStyles
            )
            result.append(table)
        }

        guard !result.isEmpty else {
            throw XLSXError.invalid("没有找到任何工作表")
        }
        return result
    }

    // MARK: - workbook

    private struct SheetRef {
        let name: String
        /// worksheets 下的文件名，如 `sheet1.xml`。
        let file: String
        /// 完整包内路径，rels 里给了绝对路径时用这个。
        let path: String
    }

    private static func parseWorkbook(_ files: [String: Data]) throws -> [SheetRef] {
        guard let data = files["xl/workbook.xml"] else { throw XLSXError.invalid("缺少 workbook.xml") }

        // sheet 的 r:id → 关系表里的 target，才能定位真实文件。
        var relations: [String: String] = [:]
        if let rels = files["xl/_rels/workbook.xml.rels"] {
            let parser = SAXHandler()
            parser.onElement = { name, attrs in
                guard name == "Relationship",
                      let id = attrs["Id"],
                      let target = attrs["Target"] else { return }
                relations[id] = target
            }
            parser.parse(rels)
        }

        var refs: [SheetRef] = []
        let parser = SAXHandler()
        parser.onElement = { name, attrs in
            guard name == "sheet", let title = attrs["name"] else { return }
            let relationID = attrs["r:id"] ?? attrs["id"] ?? ""
            let target = relations[relationID] ?? ""

            // target 可能写成 `worksheets/sheet1.xml`、`/xl/worksheets/sheet1.xml`
            // 或 `../worksheets/sheet1.xml`，统一归一成包内路径。
            let normalized = normalize(target)
            let file = normalized.split(separator: "/").last.map(String.init) ?? "sheet1.xml"
            refs.append(SheetRef(name: title, file: file, path: normalized))
        }
        parser.parse(data)

        // workbook 里没声明（或 rels 缺失）时，按 sheetN.xml 顺序兜底。
        if refs.isEmpty {
            let sheets = files.keys
                .filter { $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }
                .sorted()
            refs = sheets.enumerated().map { index, path in
                SheetRef(
                    name: "Sheet\(index + 1)",
                    file: path.split(separator: "/").last.map(String.init) ?? path,
                    path: path
                )
            }
        }

        return refs
    }

    private static func normalize(_ target: String) -> String {
        var text = target
        if text.hasPrefix("/") {
            return String(text.dropFirst())
        }
        if text.hasPrefix("xl/") {
            return text
        }
        if text.hasPrefix("../") {
            return String(text.dropFirst(3))
        }
        return "xl/" + text
    }

    // MARK: - shared strings

    private static func parseSharedStrings(_ data: Data?) -> [String] {
        guard let data else { return [] }

        var items: [String] = []
        var current = ""
        var insideItem = false
        // <si> 里可能有多段 <r><t>，富文本要拼起来而不是只取第一段。
        var insideText = false

        let parser = SAXHandler()
        parser.onElement = { name, _ in
            if name == "si" {
                insideItem = true
                current = ""
            } else if name == "t", insideItem {
                insideText = true
            }
        }
        parser.onEndElement = { name in
            if name == "t" {
                insideText = false
            } else if name == "si" {
                items.append(current)
                insideItem = false
            }
        }
        parser.onText = { text in
            if insideText { current += text }
        }
        parser.parse(data)
        return items
    }

    // MARK: - 日期样式

    /// 返回「cellXfs 下标 → 是否日期格式」的集合。
    ///
    /// Excel 的日期没有专门类型，全靠 numFmt。内置 14–22、45–47 是日期时间，
    /// 自定义格式则看 formatCode 里有没有 y/m/d/h/s。漏掉这一步会把
    /// 2026-12-01 显示成 46387 这样的序列号。
    private static func parseDateStyles(_ data: Data?) -> Set<Int> {
        guard let data else { return [] }

        var customDateFormats: Set<Int> = []
        var cellFormats: [Int] = []
        var inCellXfs = false

        let parser = SAXHandler()
        parser.onElement = { name, attrs in
            if name == "numFmt",
               let id = attrs["numFmtId"].flatMap(Int.init),
               let code = attrs["formatCode"],
               isDateFormatCode(code) {
                customDateFormats.insert(id)
            }
            if name == "cellXfs" { inCellXfs = true }
            if name == "xf", inCellXfs {
                cellFormats.append(attrs["numFmtId"].flatMap(Int.init) ?? 0)
            }
        }
        parser.onEndElement = { name in
            if name == "cellXfs" { inCellXfs = false }
        }
        parser.parse(data)

        var dateIndices: Set<Int> = []
        for (index, formatID) in cellFormats.enumerated() {
            if isBuiltinDateFormat(formatID) || customDateFormats.contains(formatID) {
                dateIndices.insert(index)
            }
        }
        return dateIndices
    }

    private static func isBuiltinDateFormat(_ id: Int) -> Bool {
        (14...22).contains(id) || (45...47).contains(id)
    }

    /// 去掉引号里的字面量、颜色段和区域前缀，再看是否含日期/时间占位符。
    static func isDateFormatCode(_ code: String) -> Bool {
        var stripped = ""
        var inQuote = false
        for character in code {
            if character == "\"" {
                inQuote.toggle()
                continue
            }
            if inQuote { continue }
            // [Red] / [$-409] 这类是颜色与区域前缀，不是格式占位符。
            if character == "[" { continue }
            stripped.append(character)
        }
        stripped = stripped.replacingOccurrences(of: "]", with: "")

        // 纯数字格式（0、#、% 等）不含这些字母，不会被误判。
        let markers = ["y", "m", "d", "h", "s", "Y", "M", "D", "H", "S"]
        return markers.contains { stripped.contains($0) }
    }

    // MARK: - sheet

    private static func parseSheet(
        _ data: Data,
        name: String,
        sharedStrings: [String],
        dateStyles: Set<Int>
    ) -> SheetTable {
        var cells: [Int: [Int: String]] = [:]
        var merges: [String] = []
        var maxRow = -1
        var maxColumn = -1

        var currentRow = -1
        var currentColumn = 0
        var cellType = ""
        var cellStyle: Int?
        var insideValue = false
        var insideInline = false
        var insideFormula = false
        var buffer = ""
        var inlineBuffer = ""
        // 公式文本。<f> 出现在 <v> 之前，所以 commit 时已经拿到。
        var formulaBuffer = ""

        let parser = SAXHandler()
        parser.onElement = { element, attrs in
            switch element {
            case "row":
                currentRow = attrs["r"].flatMap(Int.init).map { $0 - 1 } ?? (currentRow + 1)
                currentColumn = 0

            case "c":
                // 有的生成器不写 r 属性，只能按顺序递推。
                if let reference = attrs["r"], let position = columnIndex(from: reference) {
                    currentColumn = position
                }
                cellType = attrs["t"] ?? ""
                cellStyle = attrs["s"].flatMap(Int.init)
                buffer = ""
                inlineBuffer = ""

            case "v":
                insideValue = true
                buffer = ""

            case "f":
                insideFormula = true
                formulaBuffer = ""

            case "is":
                insideInline = true

            case "t":
                if insideInline { inlineBuffer = "" }

            case "mergeCell":
                if let reference = attrs["ref"] {
                    merges.append(reference)
                }

            default:
                break
            }
        }

        parser.onText = { text in
            if insideValue { buffer += text }
            if insideInline { inlineBuffer += text }
            if insideFormula { formulaBuffer += text }
        }

        parser.onEndElement = { element in
            switch element {
            case "v":
                insideValue = false

            case "f":
                insideFormula = false

            case "is":
                insideInline = false
                // inlineStr 的文本在 <is><t> 里，结束时直接落格。
                commit(inlineBuffer)

            case "c":
                commit(nil)

            default:
                break
            }
        }

        func commit(_ inlineValue: String?) {
            defer {
                currentColumn += 1
                buffer = ""
                inlineBuffer = ""
                formulaBuffer = ""
                cellType = ""
                cellStyle = nil
            }
            guard currentRow >= 0, currentColumn >= 0 else { return }

            let raw = inlineValue ?? buffer
            let text: String
            switch cellType {
            case "s":
                let index = Int(raw.trimmingCharacters(in: .whitespaces)) ?? -1
                text = sharedStrings.indices.contains(index) ? sharedStrings[index] : raw
            case "b":
                text = raw == "1" ? "TRUE" : "FALSE"
            case "inlineStr":
                text = raw
            default:
                text = formatNumberOrDate(raw, style: cellStyle, dateStyles: dateStyles)
            }

            // 公式格可能只有 <f> 而没有缓存值（openpyxl 等写入器不算公式，
            // 真实 Excel 才会同时写 <v>）。静默留空会让人以为数据丢了，
            // 所以退化显示成公式本身，至少能看出这里本该有值。
            var finalText = text
            if finalText.isEmpty,
               !formulaBuffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                finalText = "=" + formulaBuffer
            }

            // 空格子不写入，最后按矩形补齐，省内存也省得判断。
            guard !finalText.isEmpty else { return }
            cells[currentRow, default: [:]][currentColumn] = finalText
            maxRow = max(maxRow, currentRow)
            maxColumn = max(maxColumn, currentColumn)
        }

        parser.parse(data)

        guard maxRow >= 0 else {
            return SheetTable(name: name, rows: [], merges: merges)
        }

        let rows: [[String]] = (0...maxRow).map { row in
            (0...max(maxColumn, 0)).map { column in
                cells[row]?[column] ?? ""
            }
        }
        return SheetTable(name: name, rows: rows, merges: merges)
    }

    /// 数字保持原样；日期样式则把 Excel 序列号换算成日期文本。
    static func formatNumberOrDate(_ raw: String, style: Int?, dateStyles: Set<Int>) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        if let style, dateStyles.contains(style), let serial = Double(trimmed) {
            return formatExcelDate(serial)
        }

        // 浮点数去尾零，避免 1.0 这样的值把表格撑宽。
        if let value = Double(trimmed), trimmed.contains("."),
           abs(value) < 1e15, value == value.rounded() {
            return String(Int64(value))
        }
        return trimmed
    }

    /// Excel 纪元是 1899-12-30（它把 1900 当成闰年，少算了一天）。
    static func formatExcelDate(_ serial: Double) -> String {
        // 负序列号与 0 在 Excel 里是无效日期，原样保留数字。
        // 注意不能用 String(serial)：0.0 会输出 "0.0"，看着像格式坏了。
        guard serial > 0 else {
            return serial == serial.rounded() ? String(Int(serial)) : String(serial)
        }

        let seconds = serial * 86_400
        let base = Date(timeIntervalSince1970: -2_209_161_600) // 1899-12-30 UTC
        let date = base.addingTimeInterval(seconds.rounded())

        // 必须锁 UTC：base 是 UTC 纪元的绝对时刻，用本地日历代数会把
        // 时区位移算进小时里。东八区下 46387.5 会显示成 20:00 而不是 12:00。
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let parts = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: date
        )

        let hasDate = serial >= 1
        let hasTime = (serial - serial.rounded(.down)) > 0.000_1

        var text = ""
        if hasDate {
            text = String(format: "%04d-%02d-%02d", parts.year ?? 1900, parts.month ?? 1, parts.day ?? 1)
        }
        if hasTime {
            let time = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
            text = text.isEmpty ? time : text + " " + time
        }
        if text.isEmpty {
            text = String(format: "%04d-%02d-%02d", parts.year ?? 1900, parts.month ?? 1, parts.day ?? 1)
        }
        return text
    }

    /// 把 `C12` 这样的引用转成 0 基列号。
    static func columnIndex(from reference: String) -> Int? {
        var index = 0
        var foundLetter = false
        for character in reference.uppercased() {
            guard let ascii = character.asciiValue, ascii >= 65, ascii <= 90 else { break }
            foundLetter = true
            index = index * 26 + Int(ascii - 64)
        }
        guard foundLetter else { return nil }
        return index - 1
    }
}

// MARK: - SAX 辅助

/// 包一层 `XMLParser`，把回调换成闭包。
///
/// 用 SAX 而不是建 DOM：表格文档动辄几十万节点，建树没必要。
/// 解析失败时静默结束——半份数据也比整页报错有用，调用方按行数为空判断。
final class SAXHandler: NSObject, XMLParserDelegate {
    var onElement: ((String, [String: String]) -> Void)?
    var onEndElement: ((String) -> Void)?
    var onText: ((String) -> Void)?

    func parse(_ data: Data) {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldProcessNamespaces = false
        parser.parse()
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        onElement?(elementName, attributeDict)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        onEndElement?(elementName)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        onText?(string)
    }
}
