import Foundation
import AppKit

/// Headless verification of the tool logic.
///
/// Run with `DevToolbox --selftest`. Exits non-zero on the first failure so
/// it can be wired into CI or a shell check.
enum SelfTest {
    private static var failures = 0
    private static var checks = 0

    static func run() -> Never {
        print("DevToolbox — 自检\n")

        jsonFormatting()
        jsonEdgeCases()
        jsonTreeOperations()
        base64RoundTrip()
        urlCoding()
        hashing()
        numberBases()
        caseConversion()
        escaping()
        sqlFormatting()
        listOperations()
        uuidV7()
        diffing()
        yamlConversion()
        jsonPathQueries()
        jsonTableFlattening()
        htmlEntities()
        colorConversion()
        jsonTree()
        snowflake()
        excelToWord()
        gzipCompression()
        cronExpressions()
        certificateParsing()
        qrCodeRoundTrip()
        aesEncryption()

        print("\n\(checks - failures)/\(checks) 通过")
        exit(failures == 0 ? 0 : 1)
    }

    private static func expect(_ label: String, _ actual: String, _ expected: String) {
        checks += 1
        if actual == expected {
            print("  ✓ \(label)")
        } else {
            failures += 1
            print("  ✗ \(label)")
            print("      期望: \(expected.debugDescription)")
            print("      实际: \(actual.debugDescription)")
        }
    }

    private static func expectTrue(_ label: String, _ condition: Bool) {
        checks += 1
        if condition {
            print("  ✓ \(label)")
        } else {
            failures += 1
            print("  ✗ \(label)")
        }
    }

    private static func jsonFormatting() {
        print("[JSON 格式化]")
        let input = #"{"b":1,"a":[1,2],"c":{"d":true}}"#
        let formatted = (try? JSONFormatter.format(input, indentWidth: 2, minify: false)) ?? "<失败>"
        expect("缩进输出", formatted, """
        {
          "b": 1,
          "a": [
            1,
            2
          ],
          "c": {
            "d": true
          }
        }
        """)

        let minified = (try? JSONFormatter.format(formatted, indentWidth: 2, minify: true)) ?? "<失败>"
        expect("压缩输出", minified, #"{"b":1,"a":[1,2],"c":{"d":true}}"#)
    }

    private static func jsonEdgeCases() {
        print("[JSON 边界]")

        // Key order must survive — this is why we don't use JSONSerialization.
        let ordered = #"{"z":1,"a":2,"m":3}"#
        let formatted = (try? JSONFormatter.format(ordered, indentWidth: 2, minify: true)) ?? ""
        expectTrue("保留键顺序", formatted.range(of: #""z":1,"a":2,"m":3"#) != nil)

        // Integers beyond 2^53 must not be mangled.
        let big = #"{"id":123456789012345678901234567890}"#
        let bigOut = (try? JSONFormatter.format(big, indentWidth: 2, minify: true)) ?? ""
        expectTrue("大整数不丢精度", bigOut.contains("123456789012345678901234567890"))

        expectTrue("括号不匹配报错", (try? JSONFormatter.format(#"{"a":1"#, indentWidth: 2, minify: false)) == nil)
        expectTrue("非法字面量报错", (try? JSONFormatter.format(#"{"a":tru}"#, indentWidth: 2, minify: false)) == nil)
        expectTrue("字符串转义不破坏", (try? JSONFormatter.format(#"{"a":"x\"y"}"#, indentWidth: 2, minify: true)) != nil)
    }

    private static func base64RoundTrip() {
        print("[Base64]")
        let text = "你好, DevToys 🪁"
        let encoded = Data(text.utf8).base64EncodedString()
        let decoded = String(data: Data(base64Encoded: encoded)!, encoding: .utf8) ?? ""
        expect("中文往返", decoded, text)

        expect("已知向量", Data("abc".utf8).base64EncodedString(), "YWJj")

        // 解码二进制时给出可读 Hex 视图（用户实际报的 32 字节样例）。
        let binary = Data(base64Encoded: "P0/Krc47NRSFenxrX7BUBhjNXdf9F+S2fy2wOmCl2b0=")!
        let expectedHex = """
        00000000  3F 4F CA AD CE 3B 35 14  |?O...;5.|
        00000008  85 7A 7C 6B 5F B0 54 06  |.z|k_.T.|
        00000010  18 CD 5D D7 FD 17 E4 B6  |..].....|
        00000018  7F 2D B0 3A 60 A5 D9 BD  |.-.:`...|
        """
        expect("二进制 Hex 视图", Base64ToolView.hexDump(binary), expectedHex)

        let truncated = Base64ToolView.hexDump(Data((0..<20).map(UInt8.init)), limit: 4)
        expectTrue("Hex 截断提示", truncated.contains("… 仅显示前 4 字节（共 20 字节）"))
        expectTrue("Hex 截断只输出指定行", truncated.split(separator: "\n").count == 2)
    }

    private static func urlCoding() {
        print("[URL 编解码]")
        let unreserved = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
        )
        let encoded = "a b&c=d".addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
        expect("编码保留字符", encoded, "a%20b%26c%3Dd")
        expect("解码还原", encoded.removingPercentEncoding ?? "", "a b&c=d")
    }

    private static func hashing() {
        print("[哈希]")
        expect("MD5 空串", HashToolView.md5(Data()), "d41d8cd98f00b204e9800998ecf8427e")
        expect("MD5 abc", HashToolView.md5(Data("abc".utf8)), "900150983cd24fb0d6963f7d28e17f72")
        expect("SHA-1 abc", HashToolView.sha1(Data("abc".utf8)), "a9993e364706816aba3e25717850c26c9cd0d89d")
        expect(
            "SHA-256 abc",
            HashToolView.sha256(Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }

    private static func numberBases() {
        print("[进制转换]")
        expect("255 的十六进制", String(255, radix: 16).uppercased(), "FF")
        expect("255 的二进制", String(255, radix: 2), "11111111")
        expect("十六进制解析", String(Int64("FF", radix: 16) ?? -1), "255")
    }

    private static func caseConversion() {
        print("[字符串变换]")
        // Reuse the same splitting logic the tool uses.
        let parts = splitWords("getUserProfile")
        expect("拆分驼峰", parts.joined(separator: "|"), "get|User|Profile")
        expect("snake", parts.map { $0.lowercased() }.joined(separator: "_"), "get_user_profile")

        let parts2 = splitWords("user_profile-name")
        expect("拆分混合分隔符", parts2.map { $0.lowercased() }.joined(separator: "_"), "user_profile_name")
        expect("拆分连续大写", StringTransformToolView.words(in: "HTTPServer").joined(separator: "|"), "HTTP|Server")
        expect("拆分驼峰后大写", StringTransformToolView.words(in: "XMLHttpRequest").joined(separator: "|"), "XML|Http|Request")

        // 行数对齐：空行与纯符号行必须原样保留位置，否则多行对照会错位。
        let aligned = StringTransformToolView.apply(.snakeCase, to: "getUserName\n\nHTTPServer")
        expect("逐行转换保留空行", aligned, "get_user_name\n\nhttp_server")

        // 末尾换行不该多产出一个空行（行操作里 components 会多给一个 ""）。
        expect("排序忽略末尾空行", StringTransformToolView.apply(.sortLines, to: "b\na\n"), "a\nb")
        expect("去重保留首次顺序", StringTransformToolView.apply(.dedupeLines, to: "b\na\nb\na"), "b\na")

        // 数字按大小排序，不是字典序（字典序会把 10 排在 9 前面）。
        expect("排序按数字大小", StringTransformToolView.apply(.sortLines, to: "10\n9\n1"), "1\n9\n10")

        // 反转行序时末尾换行不能被当成一行空串顶到最前面。
        expect("反转行序", StringTransformToolView.apply(.reverseLines, to: "一\n二\n三"), "三\n二\n一")

        expect("删除空格保留换行", StringTransformToolView.apply(.removeSpaces, to: "a b\n\tc"), "ab\nc")
        expect("合并为单行", StringTransformToolView.apply(.joinLines, to: "a\n  b\n\tc"), "a b c")
        expect("逐行去空白", StringTransformToolView.apply(.trimLines, to: "  a  \n\tb\t"), "a\nb")
        expect("压缩空白", StringTransformToolView.apply(.collapseSpaces, to: "a   b\n  c  d"), "a b\nc d")
        expect("逐行反转字符", StringTransformToolView.apply(.reverse, to: "abc"), "cba")
        expect("空输入返回空", StringTransformToolView.apply(.upperCase, to: ""), "")
        expect("删除空行", StringTransformToolView.apply(.removeBlankLines, to: "a\n\n  \nb"), "a\nb")
        expect("按词排序", StringTransformToolView.apply(.sortWords, to: "banana apple cherry"), "apple banana cherry")
        expect("大小写互换", StringTransformToolView.apply(.swapCase, to: "AbC"), "aBc")
        expect("行号对齐宽度", StringTransformToolView.apply(.numberLines, to: "a\nb"), "1. a\n2. b")
        // 空行不编号：否则会出现孤零零的 `2.`，看着像内容被吞。
        expect("行号跳过空行", StringTransformToolView.apply(.numberLines, to: "a\n\nb"), "1. a\n\n2. b")
        expect("统计字符数", StringTransformToolView.apply(.statistics, to: "ab cd").contains("字符数: 5") ? "ok" : "bad", "ok")
        // 种子别名解析：枚举 case 名和中文显示名都要认。
        expectTrue("parse 认枚举名", StringTransformToolView.Operation.parse("sortLines") == .sortLines)
        expectTrue("parse 认显示名", StringTransformToolView.Operation.parse("按行排序") == .sortLines)

        // 改名后要能被新关键词搜到，否则用户找不到这一页。
        let meta = ToolRegistry.descriptor(for: "case").metadata
        expect("改名生效", meta.name, "字符串变换")
        expectTrue("搜「去重」命中", meta.matches("去重"))
        expectTrue("搜「反转」命中", meta.matches("反转"))
        expectTrue("搜「snake」命中", meta.matches("snake"))
        expectTrue("搜「字符串」命中", meta.matches("字符串"))
        // 旧名不该再命中，避免搜索里冒出一个已不存在的标题。
        expectTrue("旧名「命名法」不再命中", !meta.matches("命名法"))
    }

    private static func jsonTreeOperations() {
        print("[JSON 树操作]")

        let source = #"{"b":{"z":1,"a":2},"a":[3,1,2]}"#

        let sorted = (try? JSONFormatter.format(source, indentWidth: 2, minify: true, sortKeys: true)) ?? "<失败>"
        expect("递归排序键", sorted, #"{"a":[3,1,2],"b":{"a":2,"z":1}}"#)

        let unsorted = (try? JSONFormatter.format(source, indentWidth: 2, minify: true, sortKeys: false)) ?? "<失败>"
        expect("不排序保持原序", unsorted, #"{"b":{"z":1,"a":2},"a":[3,1,2]}"#)

        if let value = try? JSONValue.parse(source) {
            let stats = value.stats()
            // 1 root object + 1 nested object + 2 numbers + 1 array + 3 numbers
            expect("节点数", "\(stats.nodes)", "8")
            expect("最大深度", "\(stats.maxDepth)", "3")
            // root has 2 keys, nested object has 2 keys
            expect("键总数", "\(stats.keys)", "4")
        } else {
            expectTrue("解析统计", false)
        }

        // Escapes must survive a round trip.
        let escaped = #"{"s":"line1\nline2\ttab \"q\""}"#
        let round = (try? JSONFormatter.format(escaped, indentWidth: 2, minify: true)) ?? "<失败>"
        expect("转义往返", round, escaped)

        if let value = try? JSONValue.parse(source) {
            var options = JSONValue.FormatOptions()
            options.indentWidth = 1
            options.indentUnit = "\t"
            expectTrue("Tab 缩进", value.serialized(options: options).contains("\n\t\"a\""))
        }
    }

    private static func escaping() {
        print("[转义]")
        expect("转义换行", EscapeToolView.escape("a\nb", unicode: false), "a\\nb")
        expect("转义引号", EscapeToolView.escape(#"say "hi""#, unicode: false), #"say \"hi\""#)
        expect("转义非 ASCII", EscapeToolView.escape("中", unicode: true), "\\u4e2d")
        expect("不转义非 ASCII", EscapeToolView.escape("中", unicode: false), "中")
        expect("反转义", EscapeToolView.unescape("a\\nb\\tc"), "a\nb\tc")
        expect("反转义 unicode", EscapeToolView.unescape("\\u4e2d"), "中")
        expect("往返", EscapeToolView.unescape(EscapeToolView.escape("x\ny\tz", unicode: false)), "x\ny\tz")
        expect("emoji 转义为代理对", EscapeToolView.escape("😀", unicode: true), "\\ud83d\\ude00")
        expect("emoji 代理对反转义", EscapeToolView.unescape("\\ud83d\\ude00"), "😀")
    }

    private static func sqlFormatting() {
        print("[SQL 格式化]")
        let formatted = SQLFormatter.format(
            "select id, name from users where age > 18 and active = 1 order by id",
            uppercase: true,
            indentWidth: 2
        )
        let lines = formatted.components(separatedBy: "\n")
        expectTrue("SELECT 独占首行", lines.first?.hasPrefix("SELECT") == true)
        expectTrue("FROM 另起一行", lines.contains { $0.hasPrefix("FROM") })
        expectTrue("WHERE 另起一行", lines.contains { $0.hasPrefix("WHERE") })
        expectTrue("AND 缩进换行", lines.contains { $0.hasPrefix("  AND") })
        expectTrue("ORDER BY 另起一行", lines.contains { $0.hasPrefix("ORDER BY") })

        // Quoted strings must not be split or recased.
        let quoted = SQLFormatter.format("select 'from where' from t", uppercase: true, indentWidth: 2)
        expectTrue("字符串字面量不被改写", quoted.contains("'from where'"))

        let commented = SQLFormatter.format(
            "select id -- keep FROM\nfrom t /* WHERE x */",
            uppercase: true,
            indentWidth: 2
        )
        expectTrue("行注释保留原文", commented.contains("-- keep FROM"))
        expectTrue("块注释保留原文", commented.contains("/* WHERE x */"))
    }

    private static func listOperations() {
        print("[列表对比]")
        let a = ["apple", "banana", "cherry"]
        let b = ["banana", "Cherry", "date"]

        let key: (String) -> String = { $0.lowercased() }
        expect(
            "交集（忽略大小写）",
            a.filter { Set(b.map(key)).contains(key($0)) }.uniqued(by: key).joined(separator: ","),
            "banana,cherry"
        )
        expect(
            "仅左",
            a.filter { !Set(b.map(key)).contains(key($0)) }.uniqued(by: key).joined(separator: ","),
            "apple"
        )
        expect(
            "去重",
            ["x", "X", "y"].uniqued(by: key).joined(separator: ","),
            "x,y"
        )
    }

    private static func uuidV7() {
        print("[UUID v7]")
        let first = UUIDToolView.uuidV7()
        expect("长度", "\(first.count)", "36")
        expect("版本位", String(first[first.index(first.startIndex, offsetBy: 14)]), "7")
        expectTrue("变体位合法", ["8", "9", "a", "b"].contains(String(first[first.index(first.startIndex, offsetBy: 19)])))

        // v7 must sort chronologically.
        var previous = ""
        var monotonic = true
        for _ in 0..<20 {
            let value = UUIDToolView.uuidV7()
            if !previous.isEmpty && value < previous { monotonic = false }
            previous = value
            usleep(2_000)
        }
        expectTrue("时间有序", monotonic)
    }

    private static func diffing() {
        print("[文本对比]")
        // The view's compute is private; verify the underlying LCS behaviour
        // through a local copy with identical semantics.
        let a = ["a", "b", "c"]
        let b = ["a", "x", "c"]
        let ops = lcs(a, b)
        expect("相同行保留", ops.filter { $0 == "=a" || $0 == "=c" }.count.description, "2")
        expectTrue("检测到删除", ops.contains("-b"))
        expectTrue("检测到新增", ops.contains("+x"))

        // 拖入文件后的文本归一化：BOM、CRLF、孤立 CR、二进制拒绝。
        let bomCRLF = Data([0xEF, 0xBB, 0xBF]) + Data("a\r\nb\rc\n".utf8)
        expect("文件文本归一化", DiffToolView.normalizeLoadedText(bomCRLF) ?? "", "a\nb\nc\n")
        expectTrue("二进制文件被拒绝", DiffToolView.normalizeLoadedText(Data([0x00, 0xFF, 0xFE])) == nil)
    }

    private static func lcs(_ a: [String], _ b: [String]) -> [String] {
        var table = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                table[i][j] = a[i] == b[j]
                    ? table[i + 1][j + 1] + 1
                    : max(table[i + 1][j], table[i][j + 1])
            }
        }

        var result: [String] = []
        var i = 0
        var j = 0
        while i < a.count && j < b.count {
            if a[i] == b[j] {
                result.append("=" + a[i]); i += 1; j += 1
            } else if table[i + 1][j] >= table[i][j + 1] {
                result.append("-" + a[i]); i += 1
            } else {
                result.append("+" + b[j]); j += 1
            }
        }
        while i < a.count { result.append("-" + a[i]); i += 1 }
        while j < b.count { result.append("+" + b[j]); j += 1 }
        return result
    }

    private static func yamlConversion() {
        print("[JSON ↔ YAML]")

        let yaml = """
        name: devtoys
        enabled: true
        port: 8080
        tags:
          - swift
          - macos
        nested:
          key: value
        """
        guard let parsed = try? YAML.parse(yaml) else {
            expectTrue("YAML 解析", false)
            return
        }
        expectTrue("YAML 解析为对象", parsed.kind == .object)

        var options = JSONValue.FormatOptions()
        options.minify = true
        let asJSON = parsed.serialized(options: options)
        expect("YAML → JSON", asJSON, #"{"name":"devtoys","enabled":true,"port":8080,"tags":["swift","macos"],"nested":{"key":"value"}}"#)

        // JSON → YAML → JSON must round-trip.
        let emitted = YAML.emit(parsed)
        guard let reparsed = try? YAML.parse(emitted) else {
            expectTrue("YAML 回环解析", false)
            return
        }
        expect("YAML 往返一致", reparsed.serialized(options: options), asJSON)

        // Comments and quotes.
        let withComment = """
        # 顶部注释
        a: 1  # 行尾注释
        b: "含: 冒号"
        """
        if let commented = try? YAML.parse(withComment) {
            expect("注释被忽略", commented.serialized(options: options), #"{"a":1,"b":"含: 冒号"}"#)
        } else {
            expectTrue("注释解析", false)
        }
    }

    private static func jsonPathQueries() {
        print("[JSONPath]")

        let source = #"{"store":{"book":[{"author":"A","price":1},{"author":"B","price":2}],"open":true}}"#
        guard let root = try? JSONValue.parse(source) else {
            expectTrue("JSON 解析", false)
            return
        }

        func values(_ path: String) -> [String] {
            guard let matches = try? JSONPath.evaluate(root, path: path) else { return [] }
            var options = JSONValue.FormatOptions()
            options.minify = true
            return matches.map { $0.serialized(options: options) }
        }

        expect("根节点", values("$").count.description, "1")
        expect("字段访问", values("$.store.open").joined(), "true")
        expect("数组通配 + 字段", values("$.store.book[*].author").joined(separator: ","), #""A","B""#)
        expect("递归下降", values("$..author").joined(separator: ","), #""A","B""#)
        expect("下标访问", values("$.store.book[1].price").joined(), "2")
        expect("对象通配", values("$.store.*").count.description, "2")
        expectTrue("非法路径报错", (try? JSONPath.evaluate(root, path: "store")) == nil)
    }

    private static func jsonTableFlattening() {
        print("[JSON → 表格]")

        let source = #"[{"a":1,"b":2},{"a":3,"c":4}]"#
        guard let root = try? JSONValue.parse(source) else {
            expectTrue("JSON 解析", false)
            return
        }

        let table = JSONTable.table(from: root)
        expect("列并集", table.headers.joined(separator: ","), "a,b,c")
        expect("行数", "\(table.rows.count)", "2")
        expect("缺列补空", table.rows[1].joined(separator: "|"), "3||4")

        let csv = JSONTable.delimited(headers: table.headers, rows: table.rows, separator: ",", includeHeader: true)
        expect("CSV 首行", csv.components(separatedBy: "\n").first ?? "", "a,b,c")

        // Values containing the delimiter must be quoted.
        let tricky = JSONTable.delimited(headers: ["x"], rows: [["a,b"]], separator: ",", includeHeader: false)
        expect("逗号加引号", tricky, "\"a,b\"")

        // Nested objects flatten with dot notation.
        let nested = try? JSONValue.parse(#"{"user":{"name":"n","tags":[1,2]}}"#)
        if let nested {
            let flat = JSONTable.table(from: nested)
            expect("嵌套展平", flat.headers.joined(separator: ","), "user.name,user.tags[0],user.tags[1]")
        } else {
            expectTrue("嵌套解析", false)
        }
    }

    private static func htmlEntities() {
        print("[HTML 编解码]")
        expect("编码尖括号", HTMLToolView.encode("<a>"), "&lt;a&gt;")
        expect("编码引号", HTMLToolView.encode(#""q""#), "&quot;q&quot;")
        expect("编码与号", HTMLToolView.encode("a & b"), "a &amp; b")
        expect("解码命名实体", HTMLToolView.decode("&lt;p&gt;"), "<p>")
        expect("解码数字实体", HTMLToolView.decode("&#65;"), "A")
        expect("解码十六进制实体", HTMLToolView.decode("&#x4e2d;"), "中")
        expect("往返", HTMLToolView.decode(HTMLToolView.encode("<a href=\"x\">&</a>")), "<a href=\"x\">&</a>")
        expect("未知实体原样保留", HTMLToolView.decode("&nope;"), "&nope;")
    }

    private static func colorConversion() {
        print("[颜色]")

        guard let red = ColorMath.parse("#FF0000") else {
            expectTrue("解析 HEX", false)
            return
        }
        expect("HEX 往返", ColorMath.hex(red), "#FF0000")

        if let shorthand = ColorMath.parse("#F00") {
            expect("三位简写", ColorMath.hex(shorthand), "#FF0000")
        } else {
            expectTrue("三位简写", false)
        }

        // 不带 # 也要认，用户经常直接粘 RGB 值。
        expect("省略井号", ColorMath.parse("3B82F6").map { ColorMath.hex($0) } ?? "-", "#3B82F6")

        // 8 位带 alpha。
        if let alpha = ColorMath.parse("#3B82F680") {
            expect("八位 alpha", "\(alpha.a255)", "128")
            expect("八位 HEX", ColorMath.hex(alpha, includeAlpha: true), "#3B82F680")
        } else {
            expectTrue("八位解析", false)
        }

        let hsl = ColorMath.hsl(red)
        expect("红色色相", "\(Int((hsl.h * 360).rounded()))", "0")
        expect("红色饱和度", "\(Int((hsl.s * 100).rounded()))", "100")
        expect("红色亮度", "\(Int((hsl.l * 100).rounded()))", "50")

        if let gray = ColorMath.parse("#808080") {
            let grayHSL = ColorMath.hsl(gray)
            expect("灰色饱和度为零", "\(Int((grayHSL.s * 100).rounded()))", "0")
        } else {
            expectTrue("灰色解析", false)
        }

        // HSB 与 HSL 不同：纯红 HSB 亮度是 100%，HSL 亮度是 50%。
        let redHSB = ColorMath.hsb(red)
        expect("红色 HSB 亮度", "\(Int((redHSB.b * 100).rounded()))", "100")

        expectTrue("非法值返回 nil", ColorMath.parse("#ZZZ") == nil)
        // 3/4/6/8 位都合法（4 位是 RGBA 简写），5 位与 7 位才非法。
        expectTrue("长度不符返回 nil", ColorMath.parse("#FF000") == nil)
        expectTrue("七位非法", ColorMath.parse("#FF00000") == nil)
        expect("四位 RGBA 简写", ColorMath.parse("#F00F").map { ColorMath.hex($0, includeAlpha: true) } ?? "-", "#FF0000FF")

        // Lab：白色 L*≈100、a*≈0、b*≈0；黑色 L*≈0。
        if let white = ColorMath.parse("#FFFFFF"), let black = ColorMath.parse("#000000") {
            let whiteLab = ColorMath.lab(white)
            expect("白色 L*", "\(Int(whiteLab.l.rounded()))", "100")
            expectTrue("白色 a* 接近零", abs(whiteLab.a) < 0.01)
            expect("黑色 L*", "\(Int(ColorMath.lab(black).l.rounded()))", "0")
        }

        // 同一颜色色差必须为 0，这是 ΔE 实现正确性的硬指标。
        if let blue = ColorMath.parse("#3B82F6") {
            expect("同色 ΔE", String(format: "%.3f", ColorMath.deltaE76(blue, blue)), "0.000")
        }

        // 黑 vs 白：ΔE 应约 100（L* 0 → 100），对比度必须正好 21:1。
        if let white = ColorMath.parse("#FFFFFF"), let black = ColorMath.parse("#000000") {
            let deltaE = ColorMath.deltaE76(black, white)
            expectTrue("黑白 ΔE 约 100", abs(deltaE - 100) < 0.5)
            expect("黑白对比度", String(format: "%.2f", ColorMath.contrastRatio(black, white)), "21.00")
            expect("对比度与顺序无关",
                   String(format: "%.2f", ColorMath.contrastRatio(white, black)),
                   String(format: "%.2f", ColorMath.contrastRatio(black, white)))
        }

        // WCAG 等级边界：4.5 是 AA，7 是 AAA，低于 3 不达标。
        expect("AAA 判定", ColorMath.wcagLevel(ratio: 7.0), "AAA")
        expect("AA 判定", ColorMath.wcagLevel(ratio: 4.5), "AA")
        expect("大字号判定", ColorMath.wcagLevel(ratio: 3.0), "AA（大字号）")
        expect("不达标判定", ColorMath.wcagLevel(ratio: 2.99), "不达标")

        // 通道差带符号，方向必须跟着参数走。
        if let a = ColorMath.parse("#102030"), let b = ColorMath.parse("#203040") {
            let delta = ColorMath.channelDelta(a, b)
            expect("R 差", "\(delta.r)", "16")
            expect("G 差", "\(delta.g)", "16")
            expect("B 差", "\(delta.b)", "16")
            let reversed = ColorMath.channelDelta(b, a)
            expect("反向 R 差", "\(reversed.r)", "-16")
        }

        // 相近色的描述不能误报成「差异很大」。
        expect("极近色描述", ColorMath.describe(deltaE: 1.2), "几乎相同")
        expect("微小差异描述", ColorMath.describe(deltaE: 6), "略有差别")
        expect("明显差异描述", ColorMath.describe(deltaE: 20), "明显可辨")
        expect("极大差异描述", ColorMath.describe(deltaE: 60), "差异很大")
    }

    private static func snowflake() {
        print("[雪花 ID]")

        let unix = SnowflakeConfig(epoch: 0, workerId: 1, datacenterId: 1)

        // 手算值：1000<<22 | 1<<17 | 1<<12 | 5 = 4194439173
        let id = Snowflake.encode(
            timestampMs: 1000, datacenterId: 1, workerId: 1, sequence: 5, config: unix
        )
        expect("手算编码值", "\(id ?? -1)", "4194439173")

        // 往返一致。
        let parts = id.flatMap { Snowflake.decode($0, config: unix) }
        expect("解码时间", "\(parts?.timestampMs ?? -1)", "1000")
        expect("解码数据中心", "\(parts?.datacenterId ?? -1)", "1")
        expect("解码机器号", "\(parts?.workerId ?? -1)", "1")
        expect("解码序列", "\(parts?.sequence ?? -1)", "5")
        expect("重编码往返", "\(parts.flatMap { Snowflake.encode(parts: $0) } ?? -1)", "4194439173")

        // 纪元切换：同一 ID 解出的绝对时间应整体平移。
        let hutool = SnowflakeConfig(epoch: SnowflakeLayout.hutoolEpoch, workerId: 1, datacenterId: 1)
        let shifted = Snowflake.decode(4194439173, config: hutool)
        expect("纪元平移量", "\(shifted?.timestampMs ?? -1)", "\(1000 + SnowflakeLayout.hutoolEpoch)")
        expect("纪元记录", "\(shifted?.epoch ?? -1)", "\(SnowflakeLayout.hutoolEpoch)")

        // 号段越界与非法时间都要返回 nil，不能产生错值。
        expectTrue("机器号越界返回 nil", Snowflake.encode(
            timestampMs: 1000, datacenterId: 1, workerId: 32, sequence: 0, config: unix
        ) == nil)
        expectTrue("数据中心越界返回 nil", Snowflake.encode(
            timestampMs: 1000, datacenterId: 32, workerId: 1, sequence: 0, config: unix
        ) == nil)
        expectTrue("序列越界返回 nil", Snowflake.encode(
            timestampMs: 1000, datacenterId: 1, workerId: 1, sequence: 4096, config: unix
        ) == nil)
        expectTrue("早于纪元返回 nil", Snowflake.encode(
            timestampMs: -1, datacenterId: 1, workerId: 1, sequence: 0, config: unix
        ) == nil)
        expectTrue("超出 41 位返回 nil", Snowflake.encode(
            timestampMs: SnowflakeLayout.maxRelativeMs + 1,
            datacenterId: 1, workerId: 1, sequence: 0, config: unix
        ) == nil)
        expectTrue("负数解码返回 nil", Snowflake.decode(-1, config: unix) == nil)
        // 0 是合法的：纪元那一刻、全零号段。
        expect("零值解码", "\(Snowflake.decode(0, config: unix)?.sequence ?? -1)", "0")

        // 批量生成：从固定起点出发，先填满 4096 个再进位。
        let batch = Snowflake.generate(config: unix, count: 4100, startTimestampMs: 1000)
        expect("批量数量", "\(batch.count)", "4100")
        let first = Snowflake.decode(batch[0], config: unix)
        let last = Snowflake.decode(batch[4099], config: unix)
        expect("首个序列", "\(first?.sequence ?? -1)", "0")
        expect("首个时间", "\(first?.timestampMs ?? -1)", "1000")
        // 第 4097 个（下标 4096）应进位到下一秒毫秒、序列归零。
        let rolled = Snowflake.decode(batch[4096], config: unix)
        expect("进位时间", "\(rolled?.timestampMs ?? -1)", "1001")
        expect("进位序列", "\(rolled?.sequence ?? -1)", "0")
        expect("末位序列", "\(last?.sequence ?? -1)", "3")
        // 严格递增是整个方案的核心不变量。
        expectTrue("批量严格递增", zip(batch, batch.dropFirst()).allSatisfy { $0 < $1 })

        // 续写：从 base 的下一毫秒起、序列归零，号段沿用 base。
        let base = Snowflake.encode(
            timestampMs: 1000, datacenterId: 2, workerId: 3, sequence: 4090, config: unix
        )!
        let cont = Snowflake.continueAfter(base, count: 3, config: unix, startTimestampMs: 1001)!
        expect("续写数量", "\(cont.ids.count)", "3")
        expect("续写起点", "\(cont.startTimestampMs)", "1001")
        let c0 = Snowflake.decode(cont.ids[0], config: unix)
        let c2 = Snowflake.decode(cont.ids[2], config: unix)
        expect("续写首序列", "\(c0?.sequence ?? -1)", "0")
        expect("续写首时间", "\(c0?.timestampMs ?? -1)", "1001")
        expect("续写末序列", "\(c2?.sequence ?? -1)", "2")
        expect("续写沿用数据中心", "\(c0?.datacenterId ?? -1)", "2")
        expect("续写沿用机器号", "\(c0?.workerId ?? -1)", "3")
        expect("跳过序列数", "\(cont.skippedSequences)", "5")
        expectTrue("续写全部大于 base", cont.ids.allSatisfy { $0 > base })
        expectTrue("续写严格递增", zip(cont.ids, cont.ids.dropFirst()).allSatisfy { $0 < $1 })

        // 续写也要能跨毫秒进位。
        let longCont = Snowflake.continueAfter(base, count: 4100, config: unix, startTimestampMs: 1001)!
        let tail = Snowflake.decode(longCont.ids[4099], config: unix)
        expect("续写跨毫秒", "\(tail?.timestampMs ?? -1)", "1002")
        expect("续写跨毫秒序列", "\(tail?.sequence ?? -1)", "3")
        expectTrue("数量非法返回 nil", Snowflake.continueAfter(base, count: 0, config: unix, startTimestampMs: 1001) == nil)

        // 起点默认是当前时间，而不是 base 的下一毫秒。
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let timed = Snowflake.continueAfter(base, count: 1, config: unix)!
        expectTrue("默认起点为当前时间", abs(timed.startTimestampMs - nowMs) < 2000)
        expectTrue("默认起点大于 base", timed.startTimestampMs > base >> 22)

        // base 位于未来时不得回退，起点被抬到 base+1。
        // 注意 41 位相对毫秒上限是 2199023255551，别用过大的时间戳。
        let futureMs: Int64 = 2_000_000_000_000
        let futureBase = Snowflake.encode(
            timestampMs: futureMs, datacenterId: 2, workerId: 3, sequence: 0, config: unix
        )!
        let clamped = Snowflake.continueAfter(futureBase, count: 1, config: unix, startTimestampMs: 1000)!
        expect("未来 base 不回退", "\(clamped.startTimestampMs)", "\(futureMs + 1)")
        expectTrue("未来 base 结果更大", clamped.ids[0] > futureBase)

        // 随机间隔：相邻时间戳至少差 1ms，序列恒为 0，结果严格递增不连号。
        let spaced = Snowflake.continueAfter(
            base, count: 20, config: unix, startTimestampMs: 1001, randomGapMs: 1...5
        )!
        let spacedParts = spaced.ids.map { Snowflake.decode($0, config: unix)! }
        expectTrue("随机间隔严格递增", zip(spaced.ids, spaced.ids.dropFirst()).allSatisfy { $0 < $1 })
        expectTrue("随机间隔序列为 0", spacedParts.allSatisfy { $0.sequence == 0 })
        expectTrue("随机间隔无重复", Set(spaced.ids).count == spaced.ids.count)
        let gaps = zip(spacedParts, spacedParts.dropFirst()).map { $1.timestampMs - $0.timestampMs }
        expectTrue("随机间隔在范围内", gaps.allSatisfy { (1...5).contains($0) })
        expectTrue("随机间隔不是全连续", gaps.contains { $0 > 1 })
        expect("结束时间取末项", "\(spaced.endTimestampMs)", "\(spacedParts.last!.timestampMs)")

        // 输入解析：允许下划线与十六进制。
        expect("解析十进制", "\(Snowflake.parseID("  4194439173 ") ?? -1)", "4194439173")
        expect("解析下划线", "\(Snowflake.parseID("4_194_439_173") ?? -1)", "4194439173")
        // 4194439173 = 0xFA021005（1000<<22 | 1<<17 | 1<<12 | 5）
        expect("解析十六进制", "\(Snowflake.parseID("0xFA021005") ?? -1)", "4194439173")
        expectTrue("空串返回 nil", Snowflake.parseID("   ") == nil)
        expectTrue("非数字返回 nil", Snowflake.parseID("abc") == nil)
    }

    private static func jsonTree() {
        print("[JSON 树]")

        let source = #"{"a":1,"b":[2,3],"c":{"d":"x"}}"#
        guard let root = try? JSONValue.parse(source) else {
            expectTrue("解析样例", false)
            return
        }

        let expanded = JSONTreeBuilder.rows(root: root, collapsed: [])
        // root{ | a | b[ | 0 | 1 | ] | c{ | d | } | } = 10 行
        expect("展开行数", "\(expanded.count)", "10")
        // 行号必须连续，否则树和文本对不上。
        expect("行号连续", expanded.map(\.lineNumber).map(String.init).joined(separator: ","), "1,2,3,4,5,6,7,8,9,10")
        // 容器开始/结束的深度要一致，否则括号会视觉漂移。
        let bOpen = expanded.first { $0.path == "root.b" && $0.role == .container }
        let bClose = expanded.first { $0.path == "root.b" && $0.role == .closing }
        expect("容器开闭同深度", "\(bOpen?.depth ?? -1)/\(bClose?.depth ?? -1)", "1/1")
        expect("根缩进深度", "\(expanded[0].depth)", "0")
        expect("子节点深度", "\(expanded[1].depth)", "1")
        // 数组元素路径用下标，对象成员用键。
        expect("数组元素路径", expanded.first { $0.index == 1 }?.path ?? "", "root.b[1]")
        expect("对象成员路径", expanded.first { $0.key == "d" }?.path ?? "", "root.c.d")

        // 折叠 root.b 后，两个元素和它的闭合行都应消失。
        let folded = JSONTreeBuilder.rows(root: root, collapsed: ["root.b"])
        expect("折叠后行数", "\(folded.count)", "7")
        let bRow = folded.first { $0.path == "root.b" }
        expect("折叠态标记", "\(bRow?.isExpanded ?? true)", "false")
        expectTrue("折叠后无子元素", !folded.contains { $0.path == "root.b[0]" })
        // 折叠行的行号仍要连续（不能留空洞）。
        expect("折叠后行号连续", folded.map(\.lineNumber).map(String.init).joined(separator: ","), "1,2,3,4,5,6,7")

        // 全部折叠：只剩根和顶层成员。
        let allFolded = JSONTreeBuilder.containerPaths(root: root)
        expect("容器路径数", "\(allFolded.count)", "3")
        expectTrue("包含根", allFolded.contains("root"))

        // 路径转义：含点的键必须用 ["..."]，否则会被误读成多级。
        expect(
            "非裸键路径",
            JSONPathSegment.string(from: [.key("a.b")]),
            #"root["a.b"]"#
        )
        expect("裸键路径", JSONPathSegment.string(from: [.key("user"), .key("name")]), "root.user.name")

        // 标量预览：字符串加引号、其余原样。
        expect("字符串预览", JSONTreeBuilder.scalarPreview(.string("hi")), #""hi""#)
        expect("布尔预览", JSONTreeBuilder.scalarPreview(.bool(false)), "false")

        // 删除：数组元素、对象成员、根。
        let removedArray = root.removing(at: [.key("b"), .index(0)])
        expect(
            "删数组元素",
            removedArray.map { value -> String in
                var o = JSONValue.FormatOptions(); o.minify = true
                return value.serialized(options: o)
            } ?? "<nil>",
            #"{"a":1,"b":[3],"c":{"d":"x"}}"#
        )
        let removedKey = root.removing(at: [.key("a")])
        expect(
            "删对象成员",
            removedKey.map { value -> String in
                var o = JSONValue.FormatOptions(); o.minify = true
                return value.serialized(options: o)
            } ?? "<nil>",
            #"{"b":[2,3],"c":{"d":"x"}}"#
        )
        expectTrue("根不可删除", root.removing(at: []) == nil)
        expectTrue("越界删除返回 nil", root.removing(at: [.key("b"), .index(9)]) == nil)
        expectTrue("不存在键返回 nil", root.removing(at: [.key("zz")]) == nil)

        // 行文本渲染：折叠容器必须只输出一对括号，不能重复。
        let collapsedRows = JSONTreeBuilder.rows(root: root, collapsed: ["root"])
        expect("折叠根行文本", JSONTreeRowView.lineText(for: collapsedRows[0]), "{ … }")
        // 展开容器的开始行只有左括号，闭合行只有右括号，两者不会同现。
        let rootRow = expanded[0]
        expect("展开根开始行", JSONTreeRowView.lineText(for: rootRow), "{")
        let rootClose = expanded.first { $0.role == .closing && $0.segments.isEmpty }
        expect("展开根闭合行", JSONTreeRowView.lineText(for: rootClose!), "}")
        // 折叠的非末位容器要补逗号。
        let bFoldedRow = JSONTreeBuilder.rows(root: root, collapsed: ["root.b"])
            .first { $0.path == "root.b" }!
        expect("折叠数组带逗号", JSONTreeRowView.lineText(for: bFoldedRow), #""b": [ … ],"#)
        // 标量行：键名 + 值 + 非末位逗号。
        let aRow = expanded.first { $0.key == "a" }!
        expect("标量成员行", JSONTreeRowView.lineText(for: aRow), #""a": 1,"#)
        // 数组末位元素不带逗号。
        let lastItem = expanded.first { $0.index == 1 }!
        expect("末位元素无逗号", JSONTreeRowView.lineText(for: lastItem), "3")

        // 取值：路径存在与不存在。
        expectTrue("按路径取值", root.value(at: [.key("b"), .index(1)]) != nil)
        expectTrue("越界取值返回 nil", root.value(at: [.key("b"), .index(5)]) == nil)
    }

    /// Mirrors `StringTransformToolView.words(in:)`.
    private static func splitWords(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        for character in text {
            if !character.isLetter && !character.isNumber {
                if !current.isEmpty { result.append(current); current = "" }
                continue
            }
            if character.isUppercase, let last = current.last, last.isLowercase || last.isNumber {
                result.append(current)
                current = ""
            }
            current.append(character)
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    // MARK: - Excel 转 Word

    private static func excelToWord() {
        print("[Excel 转 Word]")

        // A1 列号换算：单字母、双字母、三字母都要对。
        expect("列号 A", "\(XLSXReader.columnIndex(from: "A") ?? -1)", "0")
        expect("列号 Z", "\(XLSXReader.columnIndex(from: "Z") ?? -1)", "25")
        expect("列号 AA", "\(XLSXReader.columnIndex(from: "AA") ?? -1)", "26")
        expect("列号 AB12", "\(XLSXReader.columnIndex(from: "AB12") ?? -1)", "27")
        expect("列号 AAA", "\(XLSXReader.columnIndex(from: "AAA") ?? -1)", "702")
        expectTrue("列号非法引用返回 nil", XLSXReader.columnIndex(from: "12") == nil)

        // 日期序列号（1899-12-30 起算）。这三个值是 python 算出来的，
        // 别凭印象写：46387 是 2026-12-31 不是 12-01。
        expect("日期序列号 46387", XLSXReader.formatExcelDate(46387), "2026-12-31")
        expect("日期序列号 45000", XLSXReader.formatExcelDate(45000), "2023-03-15")
        // 0.5 表示中午 12:00。本地时区若没锁 UTC 会变成 20:00。
        expect("日期含时间", XLSXReader.formatExcelDate(46387.5), "2026-12-31 12:00")
        expect("纪元零点不崩", XLSXReader.formatExcelDate(0), "0")

        // 数字格式化：整数值去尾零，非整数原样。
        expect("整数字面量去尾零", XLSXReader.formatNumberOrDate("1.0", style: nil, dateStyles: []), "1")
        expect("整数保留", XLSXReader.formatNumberOrDate("12800", style: nil, dateStyles: []), "12800")
        expect("小数保留", XLSXReader.formatNumberOrDate("3.14", style: nil, dateStyles: []), "3.14")
        expect("空值", XLSXReader.formatNumberOrDate("  ", style: nil, dateStyles: []), "")
        expect("带样式转日期", XLSXReader.formatNumberOrDate("46387", style: 0, dateStyles: [0]), "2026-12-31")
        // 无样式时同一串数字必须保持原样，不能误当日期。
        expect("无样式不动", XLSXReader.formatNumberOrDate("46387", style: 0, dateStyles: []), "46387")

        // 格式码识别：纯数字格式不能被误判成日期。
        expectTrue("格式码 yyyy-mm-dd 是日期", XLSXReader.isDateFormatCode("yyyy-mm-dd"))
        expectTrue("格式码 h:mm 是日期", XLSXReader.isDateFormatCode("h:mm"))
        expectTrue("格式码 0.00 不是日期", !XLSXReader.isDateFormatCode("0.00"))
        expectTrue("格式码 #,##0 不是日期", !XLSXReader.isDateFormatCode("#,##0"))
        expectTrue("格式码引号内字母不算", !XLSXReader.isDateFormatCode("\"day\""))
        expectTrue("格式码带颜色前缀", XLSXReader.isDateFormatCode("[Red]yyyy/m/d"))

        // zip 往返：整个工具的地基，读写必须严格对齐。
        let payload = String(repeating: "压缩测试内容 ", count: 40)
        let archive = ZipArchive.build([
            ("a.txt", Data("hello".utf8)),
            ("b/long.txt", Data(payload.utf8))
        ])
        expectTrue("zip 有魔数 PK", archive.starts(with: [0x50, 0x4B]))

        if let restored = try? ZipArchive.extract(archive) {
            expect("zip 条目数", "\(restored.count)", "2")
            expect("zip 短内容", String(data: restored["a.txt"] ?? Data(), encoding: .utf8) ?? "<无>", "hello")
            expect("zip 长内容往返", String(data: restored["b/long.txt"] ?? Data(), encoding: .utf8) ?? "<无>", payload)
        } else {
            expect("zip 解压", "失败", "成功")
        }

        expectTrue("crc32 已知值", ZipArchive.crc32(Data("123456789".utf8)) == 0xCBF4_3926)
        expectTrue("非 zip 数据被拒", (try? ZipArchive.extract(Data("not a zip".utf8))) == nil)

        // 构造最小 xlsx 再读回来，覆盖共享串 / 日期样式 / 布尔 / 内联串 / 合并。
        do {
            let parsed = try XLSXReader.read(buildSampleXLSX())
            expect("解析出工作表数", "\(parsed.count)", "1")
            let table = parsed.first

            expect("表名", table?.name ?? "<无>", "销售明细")
            expect("行数", "\(table?.rowCount ?? -1)", "4")
            expect("列数", "\(table?.columnCount ?? -1)", "3")

            expect("表头第一格", table?.rows.first?.first ?? "<无>", "订单号")
            expect("文本格", table?.rows[1][0] ?? "<无>", "SO-1001")
            expect("数字格", table?.rows[1][1] ?? "<无>", "12800")
            expect("日期格", table?.rows[1][2] ?? "<无>", "2026-12-31")
            expect("布尔格", table?.rows[2][0] ?? "<无>", "TRUE")
            expect("内联字符串", table?.rows[3][0] ?? "<无>", "内联")
            expect("缺列补空保持矩形", "\(table?.rows[3].count ?? -1)", "3")
            expect("合并区数量", "\(table?.merges.count ?? -1)", "1")
            expect("合并区引用", table?.merges.first ?? "<无>", "A1:C1")
        } catch {
            expect("解析示例 xlsx", "\(error)", "成功")
        }

        // 非 xlsx 输入要给明确错误，不能抛到界面上变成空白。
        expectTrue("乱码数据被拒", (try? XLSXReader.read(Data("garbage".utf8))) == nil)

        // 旧版 .xls 是 OLE 复合文档，报错必须点明「另存为 xlsx」，
        // 只说「不是 zip」用户没法自救。
        let ole = Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1] + [UInt8](repeating: 0, count: 64))
        var oleMessage = ""
        do {
            _ = try XLSXReader.read(ole)
        } catch {
            oleMessage = "\(error)"
        }
        expectTrue("xls 报错提到另存为", oleMessage.contains("另存为"))
        expectTrue("xls 报错提到 xlsx", oleMessage.contains(".xlsx"))

        // docx 生成：解压后检查部件齐全且 XML 能被解析器读通。
        let table = SheetTable(
            name: "测试",
            rows: [["姓名", "分数"], ["张三", "90"], ["李四 & 王五", "<80>"]],
            merges: []
        )
        let docx = DocxWriter.build(sheets: [table], options: DocxWriter.Options(title: "成绩单"))

        if let parts = try? ZipArchive.extract(docx) {
            expect("docx 部件数", "\(parts.count)", "3")
            expectTrue("有 [Content_Types].xml", parts["[Content_Types].xml"] != nil)
            // 少了这个文件 Word 会报「文件已损坏」，必须存在。
            expectTrue("有 _rels/.rels", parts["_rels/.rels"] != nil)
            expectTrue("有 word/document.xml", parts["word/document.xml"] != nil)

            if let xml = parts["word/document.xml"].flatMap({ String(data: $0, encoding: .utf8) }) {
                expectTrue("document.xml 是合法 XML", isWellFormedXML(xml))
                expectTrue("含表格元素", xml.contains("<w:tbl>"))
                expectTrue("标题已写入", xml.contains("成绩单"))
                expectTrue("横向纸张", xml.contains("landscape"))
                let ampEntity = "&" + "amp;"
                expectTrue("& 已转义", xml.contains(ampEntity))
                let ltEntity = "&" + "lt;"
                expectTrue("< 已转义", xml.contains(ltEntity))
                // 正确转义只应出现一次，要防的是被转了两遍。
                let doubleEscaped = "&" + "amp;amp;"
                expectTrue("实体未被二次转义", !xml.contains(doubleEscaped))
                // body 以 tbl 结尾是非法结构，表格后面必须还有段落。
                expectTrue("表格后跟段落", !xml.contains("</w:tbl></w:body>"))
            } else {
                expect("读出 document.xml", "失败", "成功")
            }
        } else {
            expect("解压 docx", "失败", "成功")
        }

        // 横向合并 A1:B1：第一行只输出一个 tc，带 gridSpan=2。
        let merged = SheetTable(
            name: "合并",
            rows: [["跨两列", "", "第三列"], ["a", "b", "c"]],
            merges: ["A1:B1"]
        )
        if let parts = try? ZipArchive.extract(DocxWriter.build(sheets: [merged], options: DocxWriter.Options())),
           let xml = parts["word/document.xml"].flatMap({ String(data: $0, encoding: .utf8) }) {
            expectTrue("横向合并有 gridSpan", xml.contains("<w:gridSpan w:val=\"2\"/>"))
            expectTrue("横向合并后仍合法", isWellFormedXML(xml))
        } else {
            expect("横向合并生成", "失败", "成功")
        }

        // 纵向合并 C1:C2：第二行该列是 vMerge 延续格。
        let vertical = SheetTable(
            name: "纵向",
            rows: [["a", "b", "纵向"], ["c", "d", ""]],
            merges: ["C1:C2"]
        )
        if let parts = try? ZipArchive.extract(DocxWriter.build(sheets: [vertical], options: DocxWriter.Options())),
           let xml = parts["word/document.xml"].flatMap({ String(data: $0, encoding: .utf8) }) {
            expectTrue("纵向合并 restart", xml.contains("<w:vMerge w:val=\"restart\"/>"))
            expectTrue("纵向合并延续", xml.contains("<w:vMerge/>"))
        } else {
            expect("纵向合并生成", "失败", "成功")
        }

        // 空表、多表都要能生成。
        let emptyDocx = DocxWriter.build(
            sheets: [SheetTable(name: "空", rows: [], merges: [])],
            options: DocxWriter.Options()
        )
        expectTrue("空表可生成 docx", (try? ZipArchive.extract(emptyDocx)) != nil)

        let twoSheets = DocxWriter.build(
            sheets: [table, table],
            options: DocxWriter.Options(title: "两表")
        )
        expectTrue("多表可生成 docx", (try? ZipArchive.extract(twoSheets)) != nil)

        // 控制字符必须剔除：0x01 在 XML 1.0 里非法，留着整份文档打不开。
        expect("控制字符被剔除", DocxWriter.xmlEscape("a\u{01}b"), "ab")
        expect("制表符保留", DocxWriter.xmlEscape("a\tb"), "a\tb")
        expect("换行保留", DocxWriter.xmlEscape("a\nb"), "a\nb")
        let quoteEntity = "&" + "quot;x" + "&" + "quot;"
        expect("引号转义", DocxWriter.xmlEscape("\"x\""), quoteEntity)
        let tagEntity = "&" + "lt;a" + "&" + "gt;"
        expect("尖括号转义", DocxWriter.xmlEscape("<a>"), tagEntity)

        // 界面复制用的 TSV：制表符与换行必须替换，否则粘回 Excel 会错列。
        let tsvSource = SheetTable(
            name: "t",
            rows: [["a\tb", "c\nd"], ["e", "f"]],
            merges: []
        )
        expect("TSV 内容", ExcelToWordTool.tsv(tsvSource, limit: 10), "a b\tc d\ne\tf")
        expect("TSV 限行", ExcelToWordTool.tsv(tsvSource, limit: 1), "a b\tc d")
    }

    /// 用最小 OOXML 搭一份 xlsx：共享串、日期样式、布尔格、内联串、
    /// 合并单元格都覆盖到，缺列也留了一行。
    private static func buildSampleXLSX() -> Data {
        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
        <Default Extension="xml" ContentType="application/xml"/>\
        <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>\
        <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>\
        <Override PartName="/xl/sharedStrings.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml"/>\
        <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>\
        </Types>
        """

        let rootRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>\
        </Relationships>
        """

        let workbook = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" \
        xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">\
        <sheets><sheet name="销售明细" sheetId="1" r:id="rId1"/></sheets></workbook>
        """

        // target 故意写成相对 worksheets/sheet1.xml，验证归一化能拼出正确路径。
        let workbookRels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>\
        <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings" Target="sharedStrings.xml"/>\
        <Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>\
        </Relationships>
        """

        let sharedStrings = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" count="3" uniqueCount="3">\
        <si><t>订单号</t></si><si><t>金额</t></si><si><t>SO-1001</t></si></sst>
        """

        // cellXfs 第 0 项常规，第 1 项用内置日期 numFmtId=14。
        let styles = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">\
        <cellXfs count="2"><xf numFmtId="0"/><xf numFmtId="14" applyNumberFormat="1"/></cellXfs>\
        </styleSheet>
        """

        let sheet = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">\
        <sheetData>\
        <row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c><c r="C1" t="s"><v>2</v></c></row>\
        <row r="2"><c r="A2" t="s"><v>2</v></c><c r="B2"><v>12800</v></c><c r="C2" s="1"><v>46387</v></c></row>\
        <row r="3"><c r="A3" t="b"><v>1</v></c></row>\
        <row r="4"><c r="A4" t="inlineStr"><is><t>内联</t></is></c></row>\
        </sheetData>\
        <mergeCells count="1"><mergeCell ref="A1:C1"/></mergeCells>\
        </worksheet>
        """

        return ZipArchive.build([
            ("[Content_Types].xml", Data(contentTypes.utf8)),
            ("_rels/.rels", Data(rootRels.utf8)),
            ("xl/workbook.xml", Data(workbook.utf8)),
            ("xl/_rels/workbook.xml.rels", Data(workbookRels.utf8)),
            ("xl/sharedStrings.xml", Data(sharedStrings.utf8)),
            ("xl/styles.xml", Data(styles.utf8)),
            ("xl/worksheets/sheet1.xml", Data(sheet.utf8))
        ])
    }

    /// 用 `XMLParser` 判断字符串是不是合法 XML。转义拼错时字符串匹配
    /// 可能照样通过，只有真解析才能发现。
    private static func isWellFormedXML(_ text: String) -> Bool {
        XMLParser(data: Data(text.utf8)).parse()
    }

    // MARK: - GZIP

    private static func hexData(_ hex: String) -> Data {
        let chars = Array(hex.filter { !$0.isWhitespace })
        var data = Data()
        var index = 0
        while index + 1 < chars.count {
            let pair = String(chars[index...index + 1])
            guard let byte = UInt8(pair, radix: 16) else { return data }
            data.append(byte)
            index += 2
        }
        return data
    }

    private static func gzipCompression() {
        print("[GZIP]")

        let text = "DevToolbox 压缩测试 🪁\n" + String(repeating: "abc123", count: 500)
        let original = Data(text.utf8)
        let compressed = Gzip.compress(original)
        expectTrue("输出以 1F 8B 08 开头", compressed.prefix(3) == Data([0x1F, 0x8B, 0x08]))
        expectTrue("确实压小了", compressed.count < original.count)
        let restored = (try? Gzip.decompress(compressed)) ?? Data()
        expect("往返一致", String(data: restored, encoding: .utf8) ?? "", text)

        // 系统 gzip -n 生成的真实向量：printf 'hello gzip\n' | gzip -n -c
        let vector = hexData("1f8b0800000000000003cb48cdc9c95748afca2ce00200397c63560b000000")
        let fromSystem = (try? Gzip.decompress(vector)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        expect("解压系统 gzip 输出", fromSystem, "hello gzip\n")

        // 空输入也能往返。
        let emptyGz = Gzip.compress(Data())
        let emptyOut = (try? Gzip.decompress(emptyGz)) ?? Data()
        expect("空数据往返", "\(emptyOut.count)", "0")

        // 文件名写进 FNAME 并可读回。
        let named = Gzip.compress(Data("named".utf8), fileName: "note.txt")
        let header = try? Gzip.inspect(named)
        expect("FNAME 保留文件名", header?.fileName ?? "", "note.txt")
        expect("MTIME 为 0 时不显示时间", "\(header?.mtime == nil)", "true")

        // 多成员串联（cat a.gz b.gz）。
        var concat = Gzip.compress(Data("hello ".utf8))
        concat.append(Gzip.compress(Data("world".utf8)))
        let joined = (try? Gzip.decompress(concat)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        expect("多成员串联", joined, "hello world")

        // 坏输入要明确报错。
        let notGzip = Data([0x50, 0x4B, 0x03, 0x04, 0, 0, 0, 0, 0, 0, 0, 0])
        expectTrue("非 GZIP 报错", (try? Gzip.decompress(notGzip)) == nil)

        var truncated = compressed
        truncated.removeLast(4)
        expectTrue("截断报错", (try? Gzip.decompress(truncated)) == nil)

        var corrupt = compressed
        corrupt[corrupt.count - 6] ^= 0xFF // 改坏 CRC32
        do {
            _ = try Gzip.decompress(corrupt)
            expectTrue("CRC 校验失败被拦截", false)
        } catch let error as GzipError {
            if case .checksumMismatch = error {
                expectTrue("CRC 校验失败被拦截", true)
            } else {
                expectTrue("CRC 校验失败被拦截", false)
            }
        } catch {
            expectTrue("CRC 校验失败被拦截", false)
        }

        // 大一点的数据走流式循环（超过单次 64KB 缓冲）。
        let big = Data((0..<200_000).map { UInt8($0 % 251) })
        let bigGz = Gzip.compress(big)
        let bigOut = (try? Gzip.decompress(bigGz)) ?? Data()
        expectTrue("200KB 往返一致", bigOut == big)
    }

    // MARK: - CRON

    private static func utcDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: hour, minute: minute, second: second
        )) ?? Date()
    }

    private static func formatUTC(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    private static func formatUTCFull(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    private static func cronExpressions() {
        print("[CRON]")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current

        if let expr = try? CronExpression.parse("*/15 9-17 * * 1-5") {
            expect("步长分钟", expr.minutes.map(String.init).joined(separator: ","), "0,15,30,45")
            expect("小时范围", "\(expr.hours.first ?? -1)-\(expr.hours.last ?? -1)", "9-17")
            expect("工作日", expr.daysOfWeek.map(String.init).joined(separator: ","), "1,2,3,4,5")
            expect("字段行数", "\(expr.fieldRows.count)", "5")
        } else {
            expect("解析 */15 9-17 * * 1-5", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("0 0 * JAN-MAR MON-FRI") {
            expect("月份缩写", expr.months.map(String.init).joined(separator: ","), "1,2,3")
            expect("星期缩写", expr.daysOfWeek.map(String.init).joined(separator: ","), "1,2,3,4,5")
        } else {
            expect("解析月份/星期缩写", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("0 0 L * *") {
            expectTrue("L 表示最后一天", expr.lastDayOfMonth)
            let runs = expr.nextRuns(from: utcDate(2026, 12, 18, 10, 0, 0), count: 2, calendar: calendar)
            expect("最后一天触发", runs.map(formatUTC).joined(separator: " | "), "2026-12-31 00:00 | 2027-01-31 00:00")
        } else {
            expect("解析 L", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("*/15 * * * *") {
            let runs = expr.nextRuns(from: utcDate(2026, 12, 18, 10, 7, 30), count: 4, calendar: calendar)
            expect("每 15 分钟下次时间", runs.map(formatUTC).joined(separator: " | "),
                   "2026-12-18 10:15 | 2026-12-18 10:30 | 2026-12-18 10:45 | 2026-12-18 11:00")
        } else {
            expect("解析 */15 * * * *", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("30 8 * * *") {
            expect("每天 08:30 说明", expr.summary, "每天 08:30")
            let runs = expr.nextRuns(from: utcDate(2026, 12, 18, 9, 0, 0), count: 1, calendar: calendar)
            expect("已过今天则顺延", runs.map(formatUTC).joined(), "2026-12-19 08:30")
        } else {
            expect("解析 30 8 * * *", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("0 9 * * 1") {
            let runs = expr.nextRuns(from: utcDate(2026, 12, 18, 12, 0, 0), count: 1, calendar: calendar)
            expect("下周一", runs.map(formatUTC).joined(), "2026-12-21 09:00")
        } else {
            expect("解析 0 9 * * 1", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("0 8 * * 1,3") {
            expect("每周说明", expr.summary, "每周一、周三 08:00")
        } else {
            expect("解析 0 8 * * 1,3", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("0 9 * * 1-5") {
            expect("工作日说明", expr.summary, "每周一至周五 09:00")
        } else {
            expect("解析 0 9 * * 1-5", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("0 0 * * 6,0") {
            expect("周末顺序", expr.summary, "每周六、周日 00:00")
        } else {
            expect("解析 0 0 * * 6,0", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("0 0 1 * *") {
            expect("每月说明", expr.summary, "每月 1 日 00:00")
            let runs = expr.nextRuns(from: utcDate(2026, 12, 18), count: 1, calendar: calendar)
            expect("下月 1 日", runs.map(formatUTC).joined(), "2027-01-01 00:00")
        } else {
            expect("解析 0 0 1 * *", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("* * * * *") {
            expect("每分钟说明", expr.summary, "每分钟")
        } else {
            expect("解析 * * * * *", "失败", "成功")
        }

        // 日与周都受限时是 OR：每月 1 日或每周一。
        if let expr = try? CronExpression.parse("0 0 1 * 1") {
            let runs = expr.nextRuns(from: utcDate(2026, 12, 18, 12, 0, 0), count: 3, calendar: calendar)
            expect("日/周 OR 语义", runs.map(formatUTC).joined(separator: " | "),
                   "2026-12-21 00:00 | 2026-12-28 00:00 | 2027-01-01 00:00")
        } else {
            expect("解析 0 0 1 * 1", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("0 0 29 2 *") {
            let runs = expr.nextRuns(from: utcDate(2026, 12, 18), count: 1, calendar: calendar)
            expect("闰年 2 月 29 日", runs.map(formatUTC).joined(), "2028-02-29 00:00")
        } else {
            expect("解析 0 0 29 2 *", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("@daily") {
            expect("宏 @daily", "\(expr.minuteRaw) \(expr.hourRaw) \(expr.dayOfMonthRaw) \(expr.monthRaw) \(expr.dayOfWeekRaw)", "0 0 * * *")
        } else {
            expect("解析 @daily", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("0 0 * * 7") {
            expect("星期 7 等价周日", expr.daysOfWeek.map(String.init).joined(separator: ","), "0")
        } else {
            expect("解析 0 0 * * 7", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("0 0 ? * 1") {
            expectTrue("? 当作通配", expr.domStar)
        } else {
            expect("解析 ? 通配", "失败", "成功")
        }

        // Quartz：6/7 字段，秒在前，星期 1=周日…7=周六，日/周恰好一个 ?。
        if let expr = try? CronExpression.parse("0 0 12 * * ?") {
            expect("Quartz 语法", expr.dialect.rawValue, "Quartz")
            expect("Quartz 字段行数", "\(expr.fieldRows.count)", "6")
            expect("Quartz 说明", expr.summary, "每天 12:00")
            let runs = expr.nextRuns(from: utcDate(2026, 12, 18, 13, 0, 0), count: 2, calendar: calendar)
            expect("Quartz 每天下次", runs.map(formatUTC).joined(separator: " | "),
                   "2026-12-19 12:00 | 2026-12-20 12:00")
        } else {
            expect("解析 Quartz 每天", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("*/10 * * * * ?") {
            expectTrue("Quartz 秒集合", expr.seconds == [0, 10, 20, 30, 40, 50])
            expectTrue("Quartz 需显示秒", expr.includesSeconds)
            expect("Quartz 每秒说明", expr.summary, "每分钟的第 0、10、20、30、40、50 秒")
            let runs = expr.nextRuns(from: utcDate(2026, 12, 18, 10, 0, 3), count: 3, calendar: calendar)
            expect("Quartz 10 秒步长", runs.map(formatUTCFull).joined(separator: " | "),
                   "2026-12-18 10:00:10 | 2026-12-18 10:00:20 | 2026-12-18 10:00:30")
        } else {
            expect("解析 Quartz 秒", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("0 15 10 ? * MON-FRI") {
            expect("Quartz 工作日说明", expr.summary, "每周一至周五 10:15")
            let runs = expr.nextRuns(from: utcDate(2026, 12, 18, 11, 0, 0), count: 2, calendar: calendar)
            expect("Quartz 工作日跳过周末", runs.map(formatUTC).joined(separator: " | "),
                   "2026-12-21 10:15 | 2026-12-22 10:15")
        } else {
            expect("解析 Quartz MON-FRI", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("0 0 12 ? * 6L") {
            expect("Quartz 最后周五说明", expr.summary, "每月最后一个周五 12:00")
            let runs = expr.nextRuns(from: utcDate(2026, 12, 18, 13, 0, 0), count: 2, calendar: calendar)
            expect("Quartz 最后周五", runs.map(formatUTC).joined(separator: " | "),
                   "2026-12-25 12:00 | 2027-01-29 12:00")
        } else {
            expect("解析 Quartz 6L", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("0 0 12 ? * 2#1") {
            expect("Quartz 第 N 个星期说明", expr.summary, "每月第 1 个周一 12:00")
            let runs = expr.nextRuns(from: utcDate(2026, 12, 18, 13, 0, 0), count: 1, calendar: calendar)
            expect("Quartz 第 1 个周一", runs.map(formatUTC).joined(), "2027-01-04 12:00")
        } else {
            expect("解析 Quartz 2#1", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("0 0 12 ? * FRI#2") {
            expect("Quartz 名称+#", expr.summary, "每月第 2 个周五 12:00")
            let runs = expr.nextRuns(from: utcDate(2026, 12, 18, 13, 0, 0), count: 1, calendar: calendar)
            expect("Quartz 第 2 个周五", runs.map(formatUTC).joined(), "2027-01-08 12:00")
        } else {
            expect("解析 Quartz FRI#2", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("0 0 12 15W * ?") {
            expect("Quartz W 说明", expr.summary, "每月 15 日最近的工作日 12:00")
            let runs = expr.nextRuns(from: utcDate(2027, 5, 1, 0, 0, 0), count: 1, calendar: calendar)
            expect("Quartz 15W 周六顺延到周五", runs.map(formatUTC).joined(), "2027-05-14 12:00")
        } else {
            expect("解析 Quartz 15W", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("0 0 12 LW * ?") {
            expect("Quartz LW 说明", expr.summary, "每月最后一个工作日 12:00")
            let runs = expr.nextRuns(from: utcDate(2027, 1, 1, 0, 0, 0), count: 1, calendar: calendar)
            expect("Quartz LW 周日往前", runs.map(formatUTC).joined(), "2027-01-29 12:00")
        } else {
            expect("解析 Quartz LW", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("0 0 12 L-3 * ?") {
            expect("Quartz L-3 说明", expr.summary, "每月最后一天前 3 天 12:00")
            let runs = expr.nextRuns(from: utcDate(2026, 12, 18, 13, 0, 0), count: 1, calendar: calendar)
            expect("Quartz L-3", runs.map(formatUTC).joined(), "2026-12-28 12:00")
        } else {
            expect("解析 Quartz L-3", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("0 0 12 ? * 1") {
            expect("Quartz 1 是周日", expr.summary, "每周日 12:00")
            let runs = expr.nextRuns(from: utcDate(2026, 12, 18, 13, 0, 0), count: 1, calendar: calendar)
            expect("Quartz 周日下次", runs.map(formatUTC).joined(), "2026-12-20 12:00")
        } else {
            expect("解析 Quartz 1", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("0 0 12 ? * 7") {
            expect("Quartz 7 是周六", expr.summary, "每周六 12:00")
            let runs = expr.nextRuns(from: utcDate(2026, 12, 18, 13, 0, 0), count: 1, calendar: calendar)
            expect("Quartz 周六下次", runs.map(formatUTC).joined(), "2026-12-19 12:00")
        } else {
            expect("解析 Quartz 7", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("0 12 * * 7") {
            let runs = expr.nextRuns(from: utcDate(2026, 12, 18, 13, 0, 0), count: 1, calendar: calendar)
            expect("Unix 7 仍是周日", runs.map(formatUTC).joined(), "2026-12-20 12:00")
        } else {
            expect("解析 Unix 0 12 * * 7", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("0 0 12 1 1 ? 2028") {
            expect("Quartz 年字段行数", "\(expr.fieldRows.count)", "7")
            expect("Quartz 带年说明", expr.summary, "1 月 1 日 12:00（2028 年）")
            let runs = expr.nextRuns(from: utcDate(2026, 12, 18, 13, 0, 0), count: 3, calendar: calendar)
            expect("Quartz 年字段限定", runs.map(formatUTC).joined(), "2028-01-01 12:00")
        } else {
            expect("解析 Quartz 年字段", "失败", "成功")
        }

        if let expr = try? CronExpression.parse("0 0 L * *") {
            expect("Unix L 说明", expr.summary, "每月最后一天 00:00")
        } else {
            expect("解析 Unix L", "失败", "成功")
        }

        // Quartz 非法写法。
        expectTrue("Quartz 日/周都指定报错", (try? CronExpression.parse("0 0 12 * * 1")) == nil)
        expectTrue("Quartz 日/周都问号报错", (try? CronExpression.parse("0 0 12 ? * ?")) == nil)
        expectTrue("Quartz 秒字段问号报错", (try? CronExpression.parse("? 0 12 * * ?")) == nil)
        expectTrue("Quartz 星期越界报错", (try? CronExpression.parse("0 0 12 ? * 8")) == nil)
        expectTrue("Quartz # 序号越界报错", (try? CronExpression.parse("0 0 12 ? * 5#6")) == nil)
        expectTrue("Quartz # 序号为 0 报错", (try? CronExpression.parse("0 0 12 ? * 5#0")) == nil)
        expectTrue("Quartz W 日期越界报错", (try? CronExpression.parse("0 0 12 32W * ?")) == nil)
        expectTrue("Quartz L 偏移越界报错", (try? CronExpression.parse("0 0 12 L-31 * ?")) == nil)
        expectTrue("Quartz 年字段越界报错", (try? CronExpression.parse("0 0 12 ? * 1969")) == nil)
        expectTrue("Quartz 字段数 8 报错", (try? CronExpression.parse("0 0 12 ? * ? 2028 *")) == nil)

        expect("范围压缩", CronExpression.compressRanges([0, 1, 2, 5, 7, 8]), "0-2、5、7、8")

        // 错误输入。
        expectTrue("字段不足报错", (try? CronExpression.parse("1 2 3")) == nil)
        expectTrue("分钟越界报错", (try? CronExpression.parse("60 * * * *")) == nil)
        expectTrue("步长为 0 报错", (try? CronExpression.parse("*/0 * * * *")) == nil)
        expectTrue("星期越界报错", (try? CronExpression.parse("0 0 * * 8")) == nil)
        expectTrue("范围倒置报错", (try? CronExpression.parse("5-1 * * * *")) == nil)
        expectTrue("@reboot 报错", (try? CronExpression.parse("@reboot")) == nil)
        expectTrue("未知宏报错", (try? CronExpression.parse("@every5m")) == nil)
        expectTrue("非法名称报错", (try? CronExpression.parse("0 0 * FOO *")) == nil)
        expectTrue("空表达式报错", (try? CronExpression.parse("   ")) == nil)
    }

    // MARK: - 证书

    private static let sampleRSAPEM = """
    -----BEGIN CERTIFICATE-----
    MIIEizCCA3OgAwIBAgIUEnQ9NJAFZCiyuwm2gNbvQ2H1zngwDQYJKoZIhvcNAQEL
    BQAwgZcxCzAJBgNVBAYTAkNOMREwDwYDVQQIDAhTaGFuZ2hhaTERMA8GA1UEBwwI
    U2hhbmdoYWkxFDASBgNVBAoMC0RldlRveXMgTGFiMQ4wDAYDVQQLDAVUb29sczEc
    MBoGA1UEAwwTZGV2dG95cy5leGFtcGxlLmNvbTEeMBwGCSqGSIb3DQEJARYPZGV2
    QGV4YW1wbGUuY29tMB4XDTI2MTIxODE0NTYyNVoXDTM2MTIxNTE0NTYyNVowgZcx
    CzAJBgNVBAYTAkNOMREwDwYDVQQIDAhTaGFuZ2hhaTERMA8GA1UEBwwIU2hhbmdo
    YWkxFDASBgNVBAoMC0RldlRveXMgTGFiMQ4wDAYDVQQLDAVUb29sczEcMBoGA1UE
    AwwTZGV2dG95cy5leGFtcGxlLmNvbTEeMBwGCSqGSIb3DQEJARYPZGV2QGV4YW1w
    bGUuY29tMIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAnsjVCeler6sm
    e8nDe4bt3tGYKgaNkilBhBu8NhLCTPXL72BsYaYDRs0j5UQJSyFBsbkq+N2vcAru
    pN3+u38K74xy/PGMWEEVODojvMumlauipRc2HDZUO8zuEY6F7fXfn5XEv0SSA4wu
    83BOiud8SbLjHsIvy33MBa2LCHr3fMtM6NAmQe8ecvwOOuqcSKA1fyihFAPnjYN0
    xM7/3QerH7YfE75oLVblrW6c5HezjS7M2YG2Xa7dZj4vwp+lD53LesjmIDwQiGpn
    dnouKyIbPClw8VZVMLn0Wcf4OjRJ1T2VooRsosXPCMKToI2dh58DLEGzMCUpTFd9
    uc/IqbzgtQIDAQABo4HMMIHJMB0GA1UdDgQWBBTlWS+etT6aN4l+JUXVKbCy2wHq
    vTAfBgNVHSMEGDAWgBTlWS+etT6aN4l+JUXVKbCy2wHqvTBEBgNVHREEPTA7ghNk
    ZXZ0b3lzLmV4YW1wbGUuY29tgg0qLmV4YW1wbGUuY29thwTAqAEKgQ9kZXZAZXhh
    bXBsZS5jb20wDgYDVR0PAQH/BAQDAgWgMB0GA1UdJQQWMBQGCCsGAQUFBwMBBggr
    BgEFBQcDAjASBgNVHRMBAf8ECDAGAQH/AgEBMA0GCSqGSIb3DQEBCwUAA4IBAQAR
    MLvvmPz3W/NtuNbn2K3ELf29l2Jib0e2kqjRxDvJEreAj9vllC4HkCO1Qr4Vs20E
    +yKkjj3PaS0U8WZ0dWyXFOdB5jH0fJeAuwYFs3t9obGgZvo691KGGK4s/h2KDYeo
    FruwXbhY6wTMSGaxwqQIGGpf2WoCiahA/Ez56FYypXiHTdGw1+VbAPgyw6wsTj+s
    wNyl6bkZSffI4CP9UkXO8gipA4z7wDLM+w+EpErU0nGDo0dLhFnmdmtfr1Uv+e84
    C+hxbcPU4k//BFtCln7rNT4GH5FCneJMh1Gx1AZ78NPcfzXfou+Jyfym7cLNiRCD
    TkNR5+RvG9XBWajGtVAd
    -----END CERTIFICATE-----
    """

    private static let sampleECPEM = """
    -----BEGIN CERTIFICATE-----
    MIIBgzCCASqgAwIBAgIURTtflTnYhlAIjwUcGWAxyYC27MUwCgYIKoZIzj0EAwIw
    GTEXMBUGA1UEAwwOZWMuZXhhbXBsZS5jb20wHhcNMjYxMjE4MTQ1NzMxWhcNMjcw
    MTE3MTQ1NzMxWjAZMRcwFQYDVQQDDA5lYy5leGFtcGxlLmNvbTBZMBMGByqGSM49
    AgEGCCqGSM49AwEHA0IABFeYnojeBmOxHGsS6G1OMfmvZH1PeW9o9Gb1xl/ZLeZ1
    ndMhReI2mwc76WnLtT5fBdpSBuDvOaumx/GpQfPq+5ujUDBOMB0GA1UdDgQWBBQF
    SRAp59l/lrToPet4gM0/eGnn1DAfBgNVHSMEGDAWgBQFSRAp59l/lrToPet4gM0/
    eGnn1DAMBgNVHRMBAf8EAjAAMAoGCCqGSM49BAMCA0cAMEQCIB0n+9g0Fgzyb75G
    oRXPYkXJMUT19+Svf01LQo2wGNRmAiBgZKw8+T+NYFR0vbMScF6lQMXLc5V0F3fQ
    Gl7Ag8FxVQ==
    -----END CERTIFICATE-----
    """

    private static func certificateParsing() {
        print("[证书解码]")

        guard let certs = try? X509Certificate.parseAll(sampleRSAPEM), let cert = certs.first else {
            expect("解析 RSA 证书", "失败", "成功")
            return
        }
        expect("证书数量", "\(certs.count)", "1")
        expect("版本", "\(cert.version)", "3")
        expect("序列号", cert.serialHex, "12743D3490056428B2BB09B680D6EF4361F5CE78")
        expect("序列号十进制", cert.serialDecimal, "105354052053420405327182149591603864212673515128")
        expect("签名算法", cert.signatureAlgorithmName, "sha256WithRSAEncryption")
        expect("主体 CN", cert.commonName ?? "", "devtoys.example.com")
        expect("主体组织", cert.organization ?? "", "DevToys Lab")
        expect("主体串", cert.subjectString,
               "C=CN, ST=Shanghai, L=Shanghai, O=DevToys Lab, OU=Tools, CN=devtoys.example.com, E=dev@example.com")
        expect("颁发者与主体相同", cert.issuerString, cert.subjectString)
        expect("生效时间", X509Certificate.utcDateText(cert.notBefore), "2026-12-18 14:56:25 UTC")
        expect("到期时间", X509Certificate.utcDateText(cert.notAfter), "2036-12-15 14:56:25 UTC")
        expect("公钥算法", cert.publicKeyAlgorithmName, "RSA")
        expect("公钥位数", "\(cert.publicKeyBits ?? 0)", "2048")
        expectTrue("公钥指数", cert.publicKeyDetail.contains("e = 65537"))
        expect("SHA-256 指纹", cert.sha256Fingerprint(),
               "6F:DE:17:3F:C1:98:9D:14:89:55:C5:97:4D:09:1A:2B:06:1F:2B:CB:2B:B9:BB:6C:31:E4:4D:3B:0F:67:29:04")
        expect("SHA-1 指纹", cert.sha1Fingerprint(),
               "03:95:B7:38:2D:94:67:64:AF:1D:43:C4:E1:4B:4B:0D:78:36:6B:9B")
        expect("SHA-256 Base64", cert.sha256Base64(), "b94XP8GYnRSJVcWXTQkaKwYfK8srubtsMeRNOw9nKQQ=")
        expect("CA 标志", "\(cert.isCA())", "true")
        expect("基本约束", cert.extensionValue(oid: X509Certificate.OID.basicConstraints) ?? "", "CA: TRUE，路径长度限制 1")
        expect("密钥用法", cert.extensionValue(oid: X509Certificate.OID.keyUsage) ?? "", "数字签名、密钥加密")
        expect("扩展密钥用法", cert.extensionValue(oid: X509Certificate.OID.extendedKeyUsage) ?? "",
               "TLS 服务器认证、TLS 客户端认证")
        let san = cert.extensionValue(oid: X509Certificate.OID.subjectAltName) ?? ""
        expectTrue("SAN 含 DNS", san.contains("DNS:devtoys.example.com"))
        expectTrue("SAN 含泛域名", san.contains("DNS:*.example.com"))
        expectTrue("SAN 含 IP", san.contains("IP:192.168.1.10"))
        expectTrue("SAN 含邮箱", san.contains("邮箱:dev@example.com"))
        expect("SKI", cert.extensionValue(oid: X509Certificate.OID.subjectKeyIdentifier) ?? "",
               "E5:59:2F:9E:B5:3E:9A:37:89:7E:25:45:D5:29:B0:B2:DB:01:EA:BD")
        expect("AKI 与 SKI 一致",
               cert.extensionValue(oid: X509Certificate.OID.authorityKeyIdentifier) ?? "",
               "E5:59:2F:9E:B5:3E:9A:37:89:7E:25:45:D5:29:B0:B2:DB:01:EA:BD")

        // PEM 头尾去掉、只留 Base64 也要能解析。
        let bare = sampleRSAPEM
            .replacingOccurrences(of: "-----BEGIN CERTIFICATE-----", with: "")
            .replacingOccurrences(of: "-----END CERTIFICATE-----", with: "")
        let bareCerts = (try? X509Certificate.parseAll(bare)) ?? []
        expect("裸 Base64 可解析", "\(bareCerts.count)", "1")

        // 重新包装成 PEM 再解析，指纹一致。
        let repem = X509Certificate.pem(from: cert.der)
        let again = (try? X509Certificate.parseAll(repem))?.first
        expect("PEM 往返指纹一致", again?.sha256Fingerprint() ?? "", cert.sha256Fingerprint())

        // 多证书串联。
        let chain = sampleRSAPEM + "\n" + sampleECPEM
        expect("PEM 链解析出 2 张", "\((try? X509Certificate.parseAll(chain))?.count ?? 0)", "2")

        // EC 证书。
        if let ec = (try? X509Certificate.parseAll(sampleECPEM))?.first {
            expect("EC 公钥算法", ec.publicKeyAlgorithmName, "EC")
            expect("EC 位数", "\(ec.publicKeyBits ?? 0)", "256")
            expectTrue("EC 曲线名", ec.publicKeyDetail.contains("prime256v1"))
            expect("EC 指纹", ec.sha256Fingerprint(),
                   "72:7B:3B:B6:92:15:D7:D1:77:52:E8:91:EE:E6:03:6E:A7:AF:0C:D0:2E:0F:A2:1A:E9:EE:DF:C8:69:8B:8D:A1")
            expect("EC 非 CA", "\(ec.isCA())", "false")
        } else {
            expect("解析 EC 证书", "失败", "成功")
        }

        // 错误输入。
        expectTrue("空输入报错", (try? X509Certificate.parseAll("")) == nil)
        expectTrue("乱码报错", (try? X509Certificate.parseAll("not a cert")) == nil)
        expectTrue("私钥 PEM 明确报错", (try? X509Certificate.parseAll(
            "-----BEGIN PRIVATE KEY-----\nAAAA\n-----END PRIVATE KEY-----"
        )) == nil)
    }

    // MARK: - AES 加解密

    private static func aesEncryption() {
        print("[AES]")
        let nistKey128 = try! AES.parseHex("2b7e151628aed2a6abf7158809cf4f3c")
        let nistKey192 = try! AES.parseHex("8e73b0f7da0e6452c810f32b809079e562f8ead2522c6b7b")
        let nistKey256 = try! AES.parseHex("603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4")
        let nistIV = try! AES.parseHex("000102030405060708090a0b0c0d0e0f")
        let ctrIV = try! AES.parseHex("f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff")
        let nistBlock = try! AES.parseHex("6bc1bee22e409f96e93d7e117393172a")

        // NIST SP 800-38A 标准向量（openssl enc -nopad 交叉核对一致）。
        let vectors: [(String, AESMode, Data, Data, String)] = [
            ("ECB-128", .ecb, nistKey128, Data(), "3AD77BB40D7A3660A89ECAF32466EF97"),
            ("CBC-128", .cbc, nistKey128, nistIV, "7649ABAC8119B246CEE98E9B12E9197D"),
            ("CBC-192", .cbc, nistKey192, nistIV, "4F021DB243BC633D7178183A9FA071E8"),
            ("CBC-256", .cbc, nistKey256, nistIV, "F58C4C04D6E5F1BA779EABFB5F7BFBD6"),
            ("CTR-128", .ctr, nistKey128, ctrIV, "874D6191B620E3261BEF6864990DB6CE"),
            ("CFB-128", .cfb, nistKey128, nistIV, "3B3FD92EB72DAD20333449F8E83CFB4A"),
            ("OFB-128", .ofb, nistKey128, nistIV, "3B3FD92EB72DAD20333449F8E83CFB4A")
        ]
        for (name, mode, key, iv, expectedHex) in vectors {
            let cipher = try! AES.encrypt(nistBlock, key: key, iv: iv, mode: mode, padding: .none)
            expect("\(name) 加密向量", AES.hexString(cipher), expectedHex)
            let plain = try! AES.decrypt(cipher, key: key, iv: iv, mode: mode, padding: .none)
            expect("\(name) 解密还原", AES.hexString(plain), AES.hexString(nistBlock))
        }

        // PKCS7 往返：长度不整除 16 的中文文本，五种模式全部验证。
        let message = "DevToolbox · AES 加解密 🪁 你好，世界！"
        let plaintext = Data(message.utf8)
        let passwordKey = Data("0123456789abcdef".utf8)
        for mode in AESMode.allCases {
            let iv = mode.usesIV ? nistIV : Data()
            let cipher = try! AES.encrypt(plaintext, key: passwordKey, iv: iv, mode: mode, padding: .pkcs7)
            let back = try! AES.decrypt(cipher, key: passwordKey, iv: iv, mode: mode, padding: .pkcs7)
            expect("\(mode.rawValue) PKCS7 中文往返", String(data: back, encoding: .utf8) ?? "", message)
        }

        // ZeroPadding 与 NoPadding。
        let zeroCipher = try! AES.encrypt(plaintext, key: passwordKey, iv: nistIV, mode: .cbc, padding: .zero)
        expect("ZeroPadding 长度对齐", "\(zeroCipher.count % 16)", "0")
        let zeroBack = try! AES.decrypt(zeroCipher, key: passwordKey, iv: nistIV, mode: .cbc, padding: .zero)
        expect("ZeroPadding 往返", String(data: zeroBack, encoding: .utf8) ?? "", message)

        expectTrue("NoPadding 拒绝非对齐明文",
                   (try? AES.encrypt(plaintext, key: passwordKey, iv: nistIV, mode: .cbc, padding: .none)) == nil)

        // 密钥 / IV 校验。
        expectTrue("错误密钥长度被拒",
                   (try? AES.encrypt(nistBlock, key: Data("short".utf8), iv: nistIV, mode: .cbc, padding: .pkcs7)) == nil)
        expectTrue("错误 IV 长度被拒",
                   (try? AES.encrypt(nistBlock, key: passwordKey, iv: Data([1, 2, 3]), mode: .cbc, padding: .pkcs7)) == nil)

        // 口令派生与 Hex 密钥解析。
        expect("派生 128 密钥长度", "\(AES.deriveKey(from: "mypass", size: .bits128).count)", "16")
        expect("派生 192 密钥长度", "\(AES.deriveKey(from: "mypass", size: .bits192).count)", "24")
        expect("派生 256 密钥长度", "\(AES.deriveKey(from: "mypass", size: .bits256).count)", "32")
        expect("派生密钥确定性",
               AES.hexString(AES.deriveKey(from: "abc", size: .bits256)),
               AES.hexString(AES.deriveKey(from: "abc", size: .bits256)))
        expect("Hex 密钥解析", AES.hexString(try! AES.resolveKey("2b7e151628aed2a6abf7158809cf4f3c", size: .bits128, isHex: true, deriveFromPassword: false)),
               "2B7E151628AED2A6ABF7158809CF4F3C")
        expect("空 IV 视为全 0", AES.hexString(try! AES.resolveIV("", isHex: false)), String(repeating: "00", count: 16))
        expect("随机 256 密钥长度", "\(AES.randomKeyHex(size: .bits256).count)", "64")

        // 密文格式自动识别（Base64 / Hex 都能解）。
        let cipher = try! AES.encrypt(plaintext, key: passwordKey, iv: nistIV, mode: .cbc, padding: .pkcs7)
        let b64 = AES.formatCiphertext(cipher, format: .base64)
        let hex = AES.formatCiphertext(cipher, format: .hex)
        for (label, encoded) in [("Base64", b64), ("Hex", hex)] {
            let candidates = try! AES.parseCiphertextCandidates(encoded, format: .auto)
            var recovered: Data?
            for candidate in candidates {
                recovered = try? AES.decrypt(candidate, key: passwordKey, iv: nistIV, mode: .cbc, padding: .pkcs7)
                if recovered != nil { break }
            }
            expect("Auto-detect \(label)", String(data: recovered ?? Data(), encoding: .utf8) ?? "", message)
        }

        expectTrue("非法 Hex 被拒", (try? AES.parseHex("xyz")) == nil)
        expectTrue("奇数位 Hex 被拒", (try? AES.parseHex("abc")) == nil)
        expectTrue("非法密文格式报错", (try? AES.parseCiphertextCandidates("!!!", format: .base64)) == nil)
    }

    // MARK: - 二维码

    private static func qrCodeRoundTrip() {
        print("[二维码]")
        for text in ["https://example.com/hello?x=1", "你好，二维码 🪁", "A"] {
            guard let image = QRCode.makeImage(text: text) else {
                expect("生成 \(text.prefix(12))", "失败", "成功")
                continue
            }
            let decoded = QRCode.decode(image: image)
            expectTrue("往返 \(text.prefix(12))", decoded.contains(text))
        }

        // 四种纠错级别都能生成并识别。
        for level in QRCode.CorrectionLevel.allCases {
            let image = QRCode.makeImage(text: "level-\(level.rawValue)", level: level, targetSize: 384)
            let decoded = image.flatMap { QRCode.decode(image: $0) } ?? []
            expectTrue("纠错级别 \(level.rawValue)", decoded.contains("level-\(level.rawValue)"))
        }

        expectTrue("空内容不生成", QRCode.makeImage(text: "") == nil)

        // 纯白图片识别不到二维码。
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        if let blank = CGContext(
            data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.makeImage() {
            expect("空白图无结果", "\(QRCode.decode(image: blank).count)", "0")
        } else {
            expect("创建空白图", "失败", "成功")
        }
    }
}
