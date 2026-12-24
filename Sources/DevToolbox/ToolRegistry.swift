import SwiftUI

/// Static description of a tool. Everything the sidebar and search need.
struct ToolMetadata: Identifiable, Hashable {
    let id: String
    let name: String
    let symbol: String
    let group: String
    let keywords: [String]
    var summary: String = ""

    func matches(_ query: String) -> Bool {
        if query.isEmpty { return true }
        let q = query.lowercased()
        return name.lowercased().contains(q)
            || id.lowercased().contains(q)
            || summary.lowercased().contains(q)
            || keywords.contains { $0.lowercased().contains(q) }
    }
}

/// Binds metadata to a view factory so the app can build tools from a table
/// instead of a giant `switch`.
struct ToolDescriptor: Identifiable {
    let metadata: ToolMetadata
    let makeView: () -> AnyView

    var id: String { metadata.id }
}

enum ToolRegistry {
    static let groupOrder = ["格式化", "转换", "编解码", "测试", "生成", "文本"]

    static let all: [ToolDescriptor] = [
        // MARK: 格式化
        ToolDescriptor(
            metadata: ToolMetadata(
                id: "json", name: "JSON 格式化", symbol: "curlybraces", group: "格式化",
                keywords: ["json", "format", "beautify", "minify", "sort", "校验", "排序"],
                summary: "格式化、压缩、排序键、统计结构"
            )
        ) { AnyView(JSONToolView()) },

        ToolDescriptor(
            metadata: ToolMetadata(
                id: "sql", name: "SQL 格式化", symbol: "cylinder.split.1x2", group: "格式化",
                keywords: ["sql", "format", "query", "数据库", "格式化"],
                summary: "关键字大写、按子句换行缩进"
            )
        ) { AnyView(SQLToolView()) },

        ToolDescriptor(
            metadata: ToolMetadata(
                id: "diff", name: "文本对比", symbol: "rectangle.split.2x1", group: "格式化",
                keywords: ["diff", "compare", "对比", "比较"],
                summary: "按行或按词比较，忽略空白"
            )
        ) { AnyView(DiffToolView()) },

        // MARK: 转换
        ToolDescriptor(
            metadata: ToolMetadata(
                id: "timestamp", name: "时间戳转换", symbol: "clock", group: "转换",
                keywords: ["timestamp", "unix", "epoch", "date", "时间", "时区"],
                summary: "秒/毫秒/ISO8601 互转，多时区"
            )
        ) { AnyView(TimestampToolView()) },

        ToolDescriptor(
            metadata: ToolMetadata(
                id: "numberbase", name: "进制转换", symbol: "chevron.left.forwardslash.chevron.right", group: "转换",
                keywords: ["number", "base", "hex", "binary", "进制", "十六进制"],
                summary: "2/8/10/16 互转，位视图"
            )
        ) { AnyView(NumberBaseToolView()) },

        ToolDescriptor(
            metadata: ToolMetadata(
                id: "case", name: "字符串变换", symbol: "textformat.size", group: "转换",
                // 关键词同时覆盖命名风格和文本操作，搜「去重」「反转」「排序」
                // 也能命中这一页，不必先记住它叫什么。
                keywords: [
                    "case", "camel", "snake", "kebab", "pascal", "命名", "标识符",
                    "string", "text", "transform", "字符串", "文本",
                    "reverse", "反转", "sort", "排序", "dedupe", "去重",
                    "trim", "空白", "行号", "统计", "upper", "lower", "大写", "小写"
                ],
                summary: "命名风格与文本操作，双栏实时转换"
            )
        ) { AnyView(StringTransformToolView()) },

        ToolDescriptor(
            metadata: ToolMetadata(
                id: "yaml", name: "JSON ↔ YAML", symbol: "arrow.triangle.2.circlepath", group: "转换",
                keywords: ["yaml", "yml", "json", "convert", "转换"],
                summary: "双向转换，支持常见 YAML 子集"
            )
        ) { AnyView(YAMLToolView()) },

        ToolDescriptor(
            metadata: ToolMetadata(
                id: "jsontable", name: "JSON → 表格", symbol: "tablecells", group: "转换",
                keywords: ["json", "csv", "tsv", "table", "表格", "导出"],
                summary: "对象数组展平为 CSV / TSV"
            )
        ) { AnyView(JSONTableToolView()) },

        ToolDescriptor(
            metadata: ToolMetadata(
                id: "color", name: "取色对比", symbol: "eyedropper.halffull", group: "转换",
                keywords: ["color", "hex", "rgb", "hsl", "lab", "颜色", "取色", "色板", "对比", "色差", "对比度"],
                summary: "屏幕取色存色板，选两个比色差与 WCAG 对比度"
            )
        ) { AnyView(ColorToolView()) },

        ToolDescriptor(
            metadata: ToolMetadata(
                id: "excel2word", name: "Excel 转 Word", symbol: "tablecells.badge.ellipsis", group: "转换",
                keywords: ["excel", "xlsx", "word", "docx", "表格", "转换", "导出", "文档"],
                summary: "读 xlsx 每张表，写成带表头与合并单元格的 docx"
            )
        ) { AnyView(ExcelToWordTool()) },

        // MARK: 编解码
        ToolDescriptor(
            metadata: ToolMetadata(
                id: "aes", name: "AES 加解密", symbol: "lock.shield", group: "编解码",
                keywords: [
                    "aes", "encrypt", "decrypt", "cipher", "加密", "解密", "对称加密",
                    "ecb", "cbc", "ctr", "cfb", "ofb", "pkcs7", "iv", "128", "192", "256"
                ],
                summary: "ECB/CBC/CTR/CFB/OFB，PKCS7/ZeroPadding，128/192/256 bits"
            )
        ) { AnyView(AESToolView()) },

        ToolDescriptor(
            metadata: ToolMetadata(
                id: "base64", name: "Base64", symbol: "character", group: "编解码",
                keywords: ["base64", "encode", "decode", "编码", "解码"],
                summary: "文本与文件，URL-safe，按行折行"
            )
        ) { AnyView(Base64ToolView()) },

        ToolDescriptor(
            metadata: ToolMetadata(
                id: "url", name: "URL 编解码", symbol: "link", group: "编解码",
                keywords: ["url", "percent", "encode", "decode", "转义", "参数"],
                summary: "编解码 + 拆解协议/主机/路径/查询参数"
            )
        ) { AnyView(URLToolView()) },

        ToolDescriptor(
            metadata: ToolMetadata(
                id: "jwt", name: "JWT 解码", symbol: "key.horizontal", group: "编解码",
                keywords: ["jwt", "token", "json web token", "解码", "签名"],
                summary: "解出声明、时间戳，可验 HS256 签名"
            )
        ) { AnyView(JWTToolView()) },

        ToolDescriptor(
            metadata: ToolMetadata(
                id: "escape", name: "转义 / 反转义", symbol: "arrow.left.arrow.right", group: "编解码",
                keywords: ["escape", "unescape", "转义", "换行", "unicode"],
                summary: "\\n \\t \\\" 等转义序列互转"
            )
        ) { AnyView(EscapeToolView()) },

        ToolDescriptor(
            metadata: ToolMetadata(
                id: "html", name: "HTML 编解码", symbol: "chevron.left.slash.chevron.right", group: "编解码",
                keywords: ["html", "entity", "escape", "实体", "转义"],
                summary: "命名实体与数字实体互转"
            )
        ) { AnyView(HTMLToolView()) },

        ToolDescriptor(
            metadata: ToolMetadata(
                id: "qrcode", name: "二维码编解码", symbol: "qrcode", group: "编解码",
                keywords: ["qr", "qrcode", "二维码", "扫码", "识别", "生成", "图片"],
                summary: "文本生成二维码图片，或从图片识别二维码内容"
            )
        ) { AnyView(QRToolView()) },

        ToolDescriptor(
            metadata: ToolMetadata(
                id: "cert", name: "证书解码", symbol: "checkmark.seal", group: "编解码",
                keywords: ["x509", "certificate", "pem", "der", "证书", "ssl", "tls", "指纹", "san"],
                summary: "解析 X.509 PEM/DER：主体、有效期、扩展、指纹"
            )
        ) { AnyView(CertificateToolView()) },

        ToolDescriptor(
            metadata: ToolMetadata(
                id: "gzip", name: "GZIP 压缩", symbol: "archivebox", group: "编解码",
                keywords: ["gzip", "gz", "compress", "decompress", "压缩", "解压", "deflate", "crc32"],
                summary: "文本/文件 GZIP 压缩与解压，校验 CRC32"
            )
        ) { AnyView(GzipToolView()) },

        // MARK: 测试
        ToolDescriptor(
            metadata: ToolMetadata(
                id: "regex", name: "正则测试", symbol: "text.magnifyingglass", group: "测试",
                keywords: ["regex", "regular", "pattern", "正则", "匹配", "替换"],
                summary: "实时匹配、分组、替换预览"
            )
        ) { AnyView(RegexToolView()) },

        ToolDescriptor(
            metadata: ToolMetadata(
                id: "listcompare", name: "列表对比", symbol: "list.bullet.rectangle", group: "测试",
                keywords: ["list", "set", "diff", "交集", "差集", "去重"],
                summary: "交集、差集、并集、去重"
            )
        ) { AnyView(ListCompareToolView()) },

        ToolDescriptor(
            metadata: ToolMetadata(
                id: "jsonpath", name: "JSONPath 查询", symbol: "magnifyingglass.circle", group: "测试",
                keywords: ["jsonpath", "query", "json", "查询", "提取"],
                summary: "$ .key [0] [*] ..key 递归查询"
            )
        ) { AnyView(JSONPathToolView()) },

        // MARK: 生成
        ToolDescriptor(
            metadata: ToolMetadata(
                id: "hash", name: "哈希 / 校验", symbol: "number", group: "生成",
                keywords: ["hash", "md5", "sha1", "sha256", "sha512", "hmac", "摘要"],
                summary: "四种摘要 + HMAC，支持文件"
            )
        ) { AnyView(HashToolView()) },

        ToolDescriptor(
            metadata: ToolMetadata(
                id: "uuid", name: "UUID 生成", symbol: "square.stack.3d.up", group: "生成",
                keywords: ["uuid", "guid", "random", "v4", "v7", "随机"],
                summary: "v4 / v7，可批量、可自定义格式"
            )
        ) { AnyView(UUIDToolView()) },

        ToolDescriptor(
            metadata: ToolMetadata(
                id: "snowflake", name: "雪花 ID", symbol: "snowflake", group: "生成",
                keywords: ["snowflake", "雪花", "分布式", "distributed", "twitter", "hutool", "发号器", "id"],
                summary: "41/5/5/12 位布局，可解析、可在已有 ID 后续写"
            )
        ) { AnyView(SnowflakeToolView()) },

        ToolDescriptor(
            metadata: ToolMetadata(
                id: "lorem", name: "Lorem Ipsum", symbol: "doc.text", group: "生成",
                keywords: ["lorem", "ipsum", "placeholder", "占位"],
                summary: "单词/句子/段落，可包 HTML"
            )
        ) { AnyView(LoremToolView()) },

        ToolDescriptor(
            metadata: ToolMetadata(
                id: "cron", name: "CRON 解析", symbol: "calendar.badge.clock", group: "生成",
                keywords: [
                    "cron", "crontab", "schedule", "quartz", "unix", "秒级", "6 字段", "7 字段",
                    "定时", "计划任务", "表达式", "触发时间"
                ],
                summary: "解析 Unix 5 字段 / Quartz 6-7 字段 cron，算下次触发，可视化生成"
            )
        ) { AnyView(CronToolView()) },

        // MARK: 文本
        ToolDescriptor(
            metadata: ToolMetadata(
                id: "textanalyzer", name: "文本分析", symbol: "chart.bar.doc.horizontal", group: "文本",
                keywords: ["count", "stats", "analyze", "字数", "统计", "频率"],
                summary: "字符/词/行统计与字符频率"
            )
        ) { AnyView(TextAnalyzerView()) }
    ]

    static func descriptors(in group: String) -> [ToolDescriptor] {
        all.filter { $0.metadata.group == group }
    }

    static func visibleGroups(query: String) -> [(String, [ToolDescriptor])] {
        groupOrder.compactMap { group in
            let items = descriptors(in: group).filter { $0.metadata.matches(query) }
            return items.isEmpty ? nil : (group, items)
        }
    }

    static func descriptor(for id: String) -> ToolDescriptor {
        all.first { $0.id == id } ?? all[0]
    }

    /// 按 `all` 的固定顺序返回已访问的工具。
    ///
    /// 顺序必须稳定：`RootView` 把这些视图并排放进 `ZStack`，若顺序随
    /// `Set` 的哈希变化而抖动，SwiftUI 会重排子树，输入框的焦点和光标
    /// 位置都可能被打断。
    static func visitedDescriptors(_ ids: Set<String>) -> [ToolDescriptor] {
        all.filter { ids.contains($0.id) }
    }
}
