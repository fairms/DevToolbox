# DevToolbox

macOS 原生开发者工具箱 —— 用 SwiftUI 写的单窗口桌面 App，**零第三方依赖**，所有解析与生成逻辑都是自己实现的。

- 系统要求：macOS 26+（使用 Liquid Glass）
- 工具链：Swift 6（`.swiftLanguageMode(.v5)`）
- 安装位置：`/Applications/DevToolbox.app`
- Bundle ID：`com.local.devtoolbox`

## 工具一览（28 个，6 个分组）

侧边栏支持搜索（名称、简介、关键词均参与匹配）。

### 格式化
| 工具 | 说明 |
| --- | --- |
| JSON 格式化 | 格式化、压缩、排序键、树视图、节点增删与 JSONPath 查询、统计结构 |
| SQL 格式化 | 关键字大写、按子句换行缩进 |
| 文本对比 | 字符 / 单词 / 行三档粒度，忽略空白，**拖入文件直接载入**（支持一次拖两个文件分别落左右），统一 diff 复制 |

### 转换
| 工具 | 说明 |
| --- | --- |
| 时间戳转换 | 秒 / 毫秒 / ISO 8601 互转，多时区，日期优先于四则运算解析 |
| 进制转换 | 2 / 8 / 10 / 16 互转，位视图与位翻转 |
| 字符串变换 | 命名风格与文本操作（反转、排序、去重、行号、统计、大小写）|
| JSON ↔ YAML | 双向转换，支持常见 YAML 子集 |
| JSON → 表格 | 对象数组展平为 CSV / TSV |
| 取色对比 | 屏幕取色存色板，选两色比 ΔE（CIE76）与 WCAG 对比度 |
| Excel 转 Word | 读 xlsx 每张表，写成带表头与合并单元格的 docx |

### 编解码
| 工具 | 说明 |
| --- | --- |
| AES 加解密 | ECB / CBC / CTR / CFB / OFB，PKCS7 / NoPadding / ZeroPadding，128 / 192 / 256 bits；支持 UTF-8 / Hex / Base64 明文与 Base64 / Hex / Auto-detect 密文，口令 SHA-256 派生密钥、随机密钥与 IV |
| Base64 | 文本 / 文件，URL-safe，76 字符折行；**解码二进制自动切 Hex 视图**（8 字节/行 + ASCII） |
| URL 编解码 | 编解码 + 拆解协议 / 主机 / 路径 / 查询参数 |
| JWT 解码 | 解出声明与时间戳，可验 HS256 签名 |
| 转义 / 反转义 | `\n` `\t` `\"` 等转义序列互转 |
| HTML 编解码 | 命名实体与数字实体互转 |
| 二维码编解码 | CoreImage 生成（4 模块静区）与识别，支持拖放 / 粘贴图片 |
| 证书解码 | 手写 DER 解析 X.509 PEM/DER：主体、有效期、扩展、指纹、证书链 |
| GZIP 压缩 | 文本 / 文件压缩与解压，zlib raw deflate，CRC32/ISIZE 校验，多成员串联 |

### 测试
| 工具 | 说明 |
| --- | --- |
| 正则测试 | 实时匹配、分组、替换预览 |
| 列表对比 | 交集、差集、并集、去重 |
| JSONPath 查询 | `$ .key [0] [*] ..key` 递归查询 |

### 生成
| 工具 | 说明 |
| --- | --- |
| 哈希 / 校验 | MD5、SHA-1、SHA-256、SHA-512 + HMAC，支持文件 |
| UUID 生成 | v4 / v7，可批量、可自定义格式 |
| 雪花 ID | 41/5/5/12 位布局，可解析、可在已有 ID 后续写（当前时间起点 + 可选随机间隔） |
| Lorem Ipsum | 单词 / 句子 / 段落，可包 HTML |
| CRON 解析 | **Unix 5 字段 / Quartz 6–7 字段**，中文说明、下次触发、可视化生成（含 Quartz `L`/`W`/`#`） |

### 文本
| 工具 | 说明 |
| --- | --- |
| 文本分析 | 字符 / 词 / 行统计与字符频率 |

## 构建与安装

```bash
./build.sh release
```

脚本会自动完成：编译 → 组装 `.app` bundle → ad-hoc 签名 → 结束旧进程 → `ditto` 安装到 `/Applications/DevToolbox.app` → 去掉 quarantine 属性。

单独编译（本环境需关闭 sandbox）：

```bash
swift build --disable-sandbox
```

## 自检与验证入口

```bash
# 463 项无 UI 自检，覆盖全部核心解析/生成逻辑
.build/debug/DevToolbox --selftest
# 或针对安装版
/Applications/DevToolbox.app/Contents/MacOS/DevToolbox --selftest

# 真实 xlsx → docx 端到端验收
/Applications/DevToolbox.app/Contents/MacOS/DevToolbox --e2w input.xlsx output.docx

# 真实窗口截图 / 视图树诊断（用于 UI 验证）
/Applications/DevToolbox.app/Contents/MacOS/DevToolbox \
  --live-shot /tmp/shot.png --tool cron --width 1400 --height 900 --dump-layout
```

> 验证 UI 时请一律使用 `/Applications/DevToolbox.app/Contents/MacOS/DevToolbox`，不要用 `.build` 产物——安装版经过 ad-hoc 签名，哈希与未签名的 `.build/release/DevToolbox` 不同。

## 项目结构

```
.
├── Package.swift              # SwiftPM 包定义（macOS 26+）
├── build.sh                   # 构建、签名、安装到 /Applications
├── scripts/make-icon.sh       # 由 PNG 规范化生成 AppIcon.icns
├── Resources/
│   ├── Info.plist             # Bundle 元信息
│   ├── AppIcon.icns
│   └── icon-source.png
└── Sources/DevToolbox/
    ├── App.swift              # @main 与命令行入口
    ├── ToolRegistry.swift     # 工具注册表与侧边栏搜索
    ├── Core/                  # 纯逻辑：JSON、YAML、zip/OOXML、X.509、ASN.1、zlib、AES、CRON、Snowflake、ColorMath、QRCode…
    ├── Components/            # 通用 UI：PaneBox、CodeEditor、ResultTable、FileDropZone…
    ├── Tools/                 # 各工具页视图
    ├── SelfTest.swift         # 463 项自检
    ├── LiveShot.swift         # 真实窗口截图与布局 dump
    └── Snapshots.swift        # 批量快照
```

## 设计约定

- **切页保留输入**：`RootView` 用 `ZStack + ForEach(visitedDescriptors)` 常驻已访问页面，只切 `opacity` / `allowsHitTesting`，绝不用 `.id(currentID)` 或 `if/switch` 分支重建视图。
- **零依赖**：zip/OOXML、GZIP（系统 `zlib`）、AES（系统 `CommonCrypto`）、X.509 DER、二维码（CoreImage）、CRON 全部手写或基于系统框架，不引入任何 SPM 包。
- **主操作放在卡片标题栏**：带文字的 `ActionButton` / `CopyButton`，不藏到底栏小图标里。
