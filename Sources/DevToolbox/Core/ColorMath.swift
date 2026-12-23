import Foundation

/// 颜色解析与计算。
///
/// 全部是纯函数、不依赖 AppKit，这样自测可以直接断言数值，不用先起窗口。
/// 取色页的「对比」能力依赖这里的 ΔE 与 WCAG 对比度：
///
/// - `deltaE76`：CIE76 色差。小于 2.3 时肉眼几乎分不出，是判断「两个颜色
///   到底像不像」最实用的阈值。
/// - `contrastRatio`：WCAG 2.1 相对亮度对比度，1:1 到 21:1。正文需要 ≥ 4.5，
///   大字号需要 ≥ 3。
enum ColorMath {
    struct RGBA: Equatable {
        /// 四个分量都在 0...1。
        var r: Double
        var g: Double
        var b: Double
        var a: Double

        var r255: Int { Int((r * 255).rounded()) }
        var g255: Int { Int((g * 255).rounded()) }
        var b255: Int { Int((b * 255).rounded()) }
        var a255: Int { Int((a * 255).rounded()) }
    }

    /// 宽松解析 `#RGB` / `#RGBA` / `#RRGGBB` / `#RRGGBBAA`，`#` 可省略。
    static func parse(_ hex: String) -> RGBA? {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        text = text.uppercased()

        // #RGB / #RGBA 每位重复一次展开成 6 / 8 位。
        if text.count == 3 || text.count == 4 {
            text = text.map { "\($0)\($0)" }.joined()
        }

        guard text.count == 6 || text.count == 8 else { return nil }
        guard text.allSatisfy({ $0.isHexDigit }) else { return nil }
        guard let value = UInt64(text, radix: 16) else { return nil }

        let hasAlpha = text.count == 8
        return RGBA(
            r: Double((value >> (hasAlpha ? 24 : 16)) & 0xFF) / 255,
            g: Double((value >> (hasAlpha ? 16 : 8)) & 0xFF) / 255,
            b: Double((value >> (hasAlpha ? 8 : 0)) & 0xFF) / 255,
            a: hasAlpha ? Double(value & 0xFF) / 255 : 1
        )
    }

    static func hex(_ color: RGBA, includeAlpha: Bool = false) -> String {
        if includeAlpha {
            return String(format: "#%02X%02X%02X%02X", color.r255, color.g255, color.b255, color.a255)
        }
        return String(format: "#%02X%02X%02X", color.r255, color.g255, color.b255)
    }

    static func hsl(_ color: RGBA) -> (h: Double, s: Double, l: Double) {
        let maximum = max(color.r, color.g, color.b)
        let minimum = min(color.r, color.g, color.b)
        let lightness = (maximum + minimum) / 2

        guard maximum != minimum else { return (0, 0, lightness) }

        let delta = maximum - minimum
        let saturation = lightness > 0.5
            ? delta / (2 - maximum - minimum)
            : delta / (maximum + minimum)

        var hue: Double
        switch maximum {
        case color.r: hue = (color.g - color.b) / delta + (color.g < color.b ? 6 : 0)
        case color.g: hue = (color.b - color.r) / delta + 2
        default: hue = (color.r - color.g) / delta + 4
        }

        return (hue / 6, saturation, lightness)
    }

    // MARK: - 感知差异

    /// sRGB 传递函数反解成线性光强。
    private static func linear(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    /// CIE L*a*b*（D65 白点）。
    static func lab(_ color: RGBA) -> (l: Double, a: Double, b: Double) {
        let r = linear(color.r)
        let g = linear(color.g)
        let b = linear(color.b)

        // sRGB → XYZ（D65），再按白点归一化。
        let x = (0.4124564 * r + 0.3575761 * g + 0.1804375 * b) / 0.95047
        let y = (0.2126729 * r + 0.7151522 * g + 0.0721750 * b)
        let z = (0.0193339 * r + 0.1191920 * g + 0.9503041 * b) / 1.08883

        func f(_ t: Double) -> Double {
            t > 0.008856 ? cbrt(t) : (7.787 * t + 16.0 / 116.0)
        }

        let fx = f(x)
        let fy = f(y)
        let fz = f(z)
        return (116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }

    /// CIE76 色差：两个 Lab 点在三维空间里的欧氏距离。
    ///
    /// 比 CIEDE2000 粗糙，但对「这两个色块看起来差多少」已经够用，
    /// 而且公式可手算复核，不会出现实现看着对、结果全错的情况。
    static func deltaE76(_ lhs: RGBA, _ rhs: RGBA) -> Double {
        let a = lab(lhs)
        let b = lab(rhs)
        return sqrt(pow(a.l - b.l, 2) + pow(a.a - b.a, 2) + pow(a.b - b.b, 2))
    }

    // MARK: - 对比度

    /// WCAG 相对亮度。
    static func relativeLuminance(_ color: RGBA) -> Double {
        0.2126 * linear(color.r) + 0.7152 * linear(color.g) + 0.0722 * linear(color.b)
    }

    /// WCAG 对比度，返回值 1...21。黑配白正好 21。
    static func contrastRatio(_ lhs: RGBA, _ rhs: RGBA) -> Double {
        let a = relativeLuminance(lhs)
        let b = relativeLuminance(rhs)
        let lighter = max(a, b)
        let darker = min(a, b)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// 两个颜色的通道差（0–255 量级，带符号）。
    static func channelDelta(_ lhs: RGBA, _ rhs: RGBA) -> (r: Int, g: Int, b: Int) {
        (rhs.r255 - lhs.r255, rhs.g255 - lhs.g255, rhs.b255 - lhs.b255)
    }

    /// ΔE 对应的中文描述。阈值取业界常用值。
    static func describe(deltaE: Double) -> String {
        if deltaE < 2.3 { return "几乎相同" }
        if deltaE < 10 { return "略有差别" }
        if deltaE < 30 { return "明显可辨" }
        return "差异很大"
    }

    /// WCAG 等级判定。4.5 是正文门槛，3 是大字号门槛，7 是 AAA。
    static func wcagLevel(ratio: Double) -> String {
        if ratio >= 7 { return "AAA" }
        if ratio >= 4.5 { return "AA" }
        if ratio >= 3 { return "AA（大字号）" }
        return "不达标"
    }

    /// HSB，与 AppKit 的 `getHue(_:saturation:brightness:alpha:)` 同一套定义。
    static func hsb(_ color: RGBA) -> (h: Double, s: Double, b: Double) {
        let maximum = max(color.r, color.g, color.b)
        let minimum = min(color.r, color.g, color.b)
        guard maximum > 0 else { return (0, 0, 0) }

        let delta = maximum - minimum
        let saturation = delta / maximum
        guard delta > 0 else { return (0, 0, maximum) }

        var hue: Double
        switch maximum {
        case color.r: hue = (color.g - color.b) / delta + (color.g < color.b ? 6 : 0)
        case color.g: hue = (color.b - color.r) / delta + 2
        default: hue = (color.r - color.g) / delta + 4
        }
        return (hue / 6, saturation, maximum)
    }
}
