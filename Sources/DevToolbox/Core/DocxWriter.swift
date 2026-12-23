import Foundation

/// 把表格数据写成 docx。
///
/// 手写 OOXML 而不是引第三方库：项目零依赖，而 docx 的最小可用结构其实只有
/// 四个文件（content types、根关系、document.xml、可选样式）。踩过的两个
/// 必坑点写在这里，避免以后改坏：
///
/// 1. `_rels/.rels` 不能省。少了它 Word 会报「文件已损坏」，即使
///    document.xml 完全正确。
/// 2. 表格后面必须再跟一个段落。body 以 `w:tbl` 结尾是非法结构，
///    Word 打开会提示内容有问题。
enum DocxWriter {
    struct Options {
        /// 文档标题，写在最顶部。为空则不加标题段落。
        var title: String = ""
        /// 每张表是否带工作表名做小标题。
        var includeSheetTitles: Bool = true
        /// 第一行作为表头加粗。
        var boldHeaderRow: Bool = true
        /// 横向纸张。列多的表纵向排会挤成一列一个字，默认给横向。
        var landscape: Bool = true
    }

    // A4 尺寸（twips，1 inch = 1440）。
    private static let a4Short: Int = 11_906   // 21cm
    private static let a4Long: Int = 16_838    // 29.7cm
    private static let margin: Int = 1_134     // 2cm

    static func build(sheets: [SheetTable], options: Options) -> Data {
        let pageWidth = options.landscape ? a4Long : a4Short
        let pageHeight = options.landscape ? a4Short : a4Long
        let usableWidth = pageWidth - margin * 2

        var body = ""

        if !options.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body += heading(options.title, size: 32, spaceAfter: 240)
        }

        for (index, sheet) in sheets.enumerated() {
            if index > 0 {
                // 每张表另起一页，方便打印后分发。
                body += "<w:p><w:r><w:br w:type=\"page\"/></w:r></w:p>"
            }

            if options.includeSheetTitles {
                let label = sheet.name.isEmpty ? "Sheet\(index + 1)" : sheet.name
                body += heading(label, size: 26, spaceAfter: 120)
            }

            if sheet.rows.isEmpty {
                body += paragraph("（空表）")
            } else {
                body += table(sheet, usableWidth: usableWidth, options: options)
            }

            // 表格后必须有段落，见文件头说明第 2 条。
            body += "<w:p><w:pPr><w:spacing w:after=\"0\"/></w:pPr></w:p>"
        }

        let document = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" \
        xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><w:body>\
        \(body)<w:sectPr><w:pgSz w:w="\(pageWidth)" w:h="\(pageHeight)"\(options.landscape ? " w:orient=\"landscape\"" : "")/>\
        <w:pgMar w:top="\(margin)" w:right="\(margin)" w:bottom="\(margin)" w:left="\(margin)" \
        w:header="720" w:footer="720" w:gutter="0"/></w:sectPr></w:body></w:document>
        """

        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
        <Default Extension="xml" ContentType="application/xml"/>\
        <Override PartName="/word/document.xml" \
        ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>\
        </Types>
        """

        let rootRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        <Relationship Id="rId1" \
        Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" \
        Target="word/document.xml"/></Relationships>
        """

        return ZipArchive.build([
            ("[Content_Types].xml", Data(contentTypes.utf8)),
            ("_rels/.rels", Data(rootRels.utf8)),
            ("word/document.xml", Data(document.utf8))
        ])
    }

    // MARK: - 段落

    private static func heading(_ text: String, size: Int, spaceAfter: Int) -> String {
        let escaped = xmlEscape(text)
        return "<w:p><w:pPr><w:spacing w:before=\"0\" w:after=\"\(spaceAfter)\"/></w:pPr>" +
            "<w:r><w:rPr><w:b/><w:sz w:val=\"\(size)\"/></w:rPr><w:t xml:space=\"preserve\">\(escaped)</w:t></w:r></w:p>"
    }

    private static func paragraph(_ text: String) -> String {
        "<w:p><w:r><w:t xml:space=\"preserve\">\(xmlEscape(text))</w:t></w:r></w:p>"
    }

    // MARK: - 表格

    private static func table(_ sheet: SheetTable, usableWidth: Int, options: Options) -> String {
        let columns = max(sheet.columnCount, 1)
        let columnWidth = usableWidth / columns
        let merges = mergeMap(sheet.merges)

        var grid = "<w:tblGrid>"
        for _ in 0..<columns {
            grid += "<w:gridCol w:w=\"\(columnWidth)\"/>"
        }
        grid += "</w:tblGrid>"

        var rowsXML = ""
        for (rowIndex, row) in sheet.rows.enumerated() {
            var cellsXML = ""

            for columnIndex in 0..<columns {
                let role = merges[rowIndex]?[columnIndex]

                // 横向合并中被覆盖的格子直接不输出，由起始格 gridSpan 占位。
                if case .covered = role { continue }

                let text = columnIndex < row.count ? row[columnIndex] : ""
                let isHeader = options.boldHeaderRow && rowIndex == 0

                var cellProperties = "<w:tcW w:w=\"\(columnWidth)\" w:type=\"dxa\"/>"
                if case .span(let count, let vertical) = role {
                    if count > 1 {
                        cellProperties += "<w:gridSpan w:val=\"\(count)\"/>"
                    }
                    if vertical {
                        cellProperties += "<w:vMerge w:val=\"restart\"/>"
                    }
                } else if case .verticalContinue = role {
                    cellProperties += "<w:vMerge/>"
                }

                // 单元格内容必须是至少一个段落，空也要给空段落。
                let runProperties = isHeader ? "<w:rPr><w:b/></w:rPr>" : ""
                let textXML = text.isEmpty
                    ? ""
                    : "<w:r>\(runProperties)<w:t xml:space=\"preserve\">\(xmlEscape(text))</w:t></w:r>"

                let paragraphXML = "<w:p><w:pPr><w:spacing w:before=\"20\" w:after=\"20\"/>" +
                    "<w:jc w:val=\"left\"/></w:pPr>\(textXML)</w:p>"

                cellsXML += "<w:tc><w:tcPr>\(cellProperties)</w:tcPr>\(paragraphXML)</w:tc>"
            }

            // 表头行加浅底，打印时能一眼分辨。
            let rowProperties = options.boldHeaderRow && rowIndex == 0
                ? "<w:trPr><w:tblHeader/></w:trPr>"
                : ""
            rowsXML += "<w:tr>\(rowProperties)\(cellsXML)</w:tr>"
        }

        let borders = """
        <w:tblBorders>\
        <w:top w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/>\
        <w:left w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/>\
        <w:bottom w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/>\
        <w:right w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/>\
        <w:insideH w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/>\
        <w:insideV w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/>\
        </w:tblBorders>
        """

        return "<w:tbl><w:tblPr><w:tblW w:w=\"\(usableWidth)\" w:type=\"dxa\"/>" +
            "<w:tblLayout w:type=\"fixed\"/>\(borders)</w:tblPr>\(grid)\(rowsXML)</w:tbl>"
    }

    // MARK: - 合并单元格

    private enum MergeRole {
        /// 起始格：跨 `count` 列（含本列），`vertical` 表示同时纵向合并。
        case span(count: Int, vertical: Bool)
        /// 横向被覆盖，整格不输出。
        case covered
        /// 纵向延续格，输出空 tc 带 vMerge。
        case verticalContinue
    }

    /// `A1:C3` → 每个被合并的格子对应的角色。
    private static func mergeMap(_ references: [String]) -> [Int: [Int: MergeRole]] {
        var map: [Int: [Int: MergeRole]] = [:]

        for reference in references {
            let parts = reference.split(separator: ":")
            guard parts.count == 2,
                  let start = parseCell(String(parts[0])),
                  let end = parseCell(String(parts[1])) else { continue }

            let top = min(start.row, end.row)
            let bottom = max(start.row, end.row)
            let left = min(start.column, end.column)
            let right = max(start.column, end.column)
            guard bottom > top || right > left else { continue }

            for row in top...bottom {
                for column in left...right {
                    let isOrigin = row == top && column == left
                    if isOrigin {
                        map[row, default: [:]][column] = .span(
                            count: right - left + 1,
                            vertical: bottom > top
                        )
                    } else if row == top {
                        // 与起始格同一行的右侧格子，被 gridSpan 覆盖。
                        map[row, default: [:]][column] = .covered
                    } else if column == left {
                        map[row, default: [:]][column] = .verticalContinue
                    } else {
                        map[row, default: [:]][column] = .covered
                    }
                }
            }
        }

        return map
    }

    private static func parseCell(_ reference: String) -> (row: Int, column: Int)? {
        var column = 0
        var rowText = ""
        var foundLetter = false

        for character in reference.uppercased() {
            if let ascii = character.asciiValue, ascii >= 65, ascii <= 90 {
                foundLetter = true
                column = column * 26 + Int(ascii - 64)
            } else {
                rowText.append(character)
            }
        }

        guard foundLetter, let row = Int(rowText), row > 0, column > 0 else { return nil }
        return (row - 1, column - 1)
    }

    // MARK: - XML 转义

    /// 转义 XML 特殊字符，并剔除 XML 1.0 不允许的控制字符。
    ///
    /// 单元格里带 `&` 或 emoji 后面的非法字符是真实存在的：从网页复制的内容
    /// 经常带 0x01 这类控制码，不剔除会让整份文档打不开。
    static func xmlEscape(_ text: String) -> String {
        var output = ""
        output.reserveCapacity(text.count)

        // 实体表用字符码拼，不写字面量：`&` 后面紧跟 `amp;` 这种文本
        // 在编辑器里容易被当成转义符二次处理，拼出来就废了。
        let ampersand = "&" + "amp;"
        let lessThan = "&" + "lt;"
        let greaterThan = "&" + "gt;"
        let quote = "&" + "quot;"
        let apostrophe = "&" + "apos;"

        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": output += ampersand
            case "<": output += lessThan
            case ">": output += greaterThan
            case "\"": output += quote
            case "'": output += apostrophe
            default:
                // XML 1.0 合法范围：tab / LF / CR / 0x20 以上（排除代理区与非字符）。
                let value = scalar.value
                let isValid = value == 0x09 || value == 0x0A || value == 0x0D
                    || (value >= 0x20 && value <= 0xD7FF)
                    || (value >= 0xE000 && value <= 0xFFFD)
                    || (value >= 0x10000 && value <= 0x10FFFF)
                if isValid {
                    output.unicodeScalars.append(scalar)
                }
            }
        }
        return output
    }
}
