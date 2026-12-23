import Foundation

/// `--e2w <xlsx> <docx>`：把真实文件从头走一遍，打印解析摘要。
///
/// 只做验收用，不进界面。之所以单独写一个入口，是因为界面里的载入和导出
/// 都绑定在 NSSavePanel / 拖放上，命令行既触发不了也取不到结果；
/// 而「解析对不对」必须拿真实 Office 文件验，手写样本证明不了兼容性。
enum ExcelToWordCLI {
    static func run(input: String, output: String) {
        let url = URL(fileURLWithPath: input)
        print("输入: \(url.lastPathComponent)")

        do {
            let data = try Data(contentsOf: url)
            print("大小: \(data.count) 字节")

            let sheets = try XLSXReader.read(data)
            print("工作表: \(sheets.count) 张")

            for (index, sheet) in sheets.enumerated() {
                print("\n[\(index + 1)] \(sheet.name) — \(sheet.rowCount) 行 × \(sheet.columnCount) 列，合并区 \(sheet.merges.count)")
                for row in sheet.rows.prefix(8) {
                    print("    " + row.map { "[\($0)]" }.joined(separator: " "))
                }
                if sheet.rowCount > 8 {
                    print("    … 省略 \(sheet.rowCount - 8) 行")
                }
            }

            let docx = DocxWriter.build(
                sheets: sheets,
                options: DocxWriter.Options(title: url.deletingPathExtension().lastPathComponent)
            )
            try docx.write(to: URL(fileURLWithPath: output))
            print("\n已写出: \(output)（\(docx.count) 字节）")

            // 写出去的包必须能重新读回来，否则 Word 也可能读不了。
            let parts = try ZipArchive.extract(docx)
            print("包内部件: \(parts.keys.sorted().joined(separator: ", "))")

            if let xml = parts["word/document.xml"].flatMap({ String(data: $0, encoding: .utf8) }) {
                let parser = XMLParser(data: Data(xml.utf8))
                print("document.xml 合法: \(parser.parse())")
                print("含表格: \(xml.contains("<w:tbl>"))")
                print("表格后有段落: \(!xml.contains("</w:tbl></w:body>"))")
                print("含 gridSpan: \(xml.contains("gridSpan"))")
                print("含 vMerge: \(xml.contains("vMerge"))")
            }
        } catch {
            print("失败: \(error)")
        }
    }
}
