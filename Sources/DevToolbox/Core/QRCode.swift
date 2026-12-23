import Foundation
import CoreImage

/// 二维码生成与识别，全部走系统 CoreImage（零第三方依赖）。
///
/// 生成：`CIQRCodeGenerator` 输出 1 像素/模块的小图，这里按最近邻放大并补
/// 4 模块静区（QR 规范要求），否则相机/识别器可能扫不出来。
/// 识别：`CIDetector` 的二维码检测器，一张图里有多枚二维码也能全部取出。
enum QRError: Error, CustomStringConvertible {
    case emptyInput
    case tooLong(bytes: Int, limit: Int)
    case generationFailed
    case noQRCode
    case imageUnreadable

    var description: String {
        switch self {
        case .emptyInput:
            return "请输入要生成二维码的内容"
        case .tooLong(let bytes, let limit):
            return "内容过长：\(bytes) 字节，当前纠错级别最多 \(limit) 字节"
        case .generationFailed:
            return "生成二维码失败（内容可能超出容量）"
        case .noQRCode:
            return "图片里没有识别到二维码"
        case .imageUnreadable:
            return "无法读取图片，请换一张 PNG / JPEG"
        }
    }
}

enum QRCode {
    enum CorrectionLevel: String, CaseIterable, Identifiable {
        case low = "L"
        case medium = "M"
        case quartile = "Q"
        case high = "H"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .low: return "L（7%）"
            case .medium: return "M（15%）"
            case .quartile: return "Q（25%）"
            case .high: return "H（30%）"
            }
        }

        /// 二进制模式下的最大字节数（版本 40 上限，粗略预检用）。
        var byteCapacity: Int {
            switch self {
            case .low: return 2953
            case .medium: return 2331
            case .quartile: return 1663
            case .high: return 1273
            }
        }
    }

    /// 生成二维码图片。默认放大到约 512px 边长，保证截图和保存都清晰。
    static func makeImage(
        text: String,
        level: CorrectionLevel = .medium,
        targetSize: Int = 512
    ) -> CGImage? {
        let data = Data(text.utf8)
        guard !data.isEmpty else { return nil }
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue(level.rawValue, forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }

        let extent = output.extent.integral
        let modules = Int(extent.width)
        guard modules > 0 else { return nil }

        let quiet = 4
        let totalModules = modules + quiet * 2
        let scale = max(1, targetSize / totalModules)
        let total = totalModules * scale

        let ciContext = CIContext(options: nil)
        guard let moduleImage = ciContext.createCGImage(output, from: extent) else { return nil }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: total,
            height: total,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: total, height: total))
        context.interpolationQuality = .none
        context.draw(
            moduleImage,
            in: CGRect(
                x: quiet * scale,
                y: quiet * scale,
                width: modules * scale,
                height: modules * scale
            )
        )
        return context.makeImage()
    }

    /// 识别图片中的全部二维码，按检测顺序返回文本。
    static func decode(image: CGImage) -> [String] {
        let ciImage = CIImage(cgImage: image)
        guard let detector = CIDetector(
            ofType: CIDetectorTypeQRCode,
            context: nil,
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        ) else { return [] }
        let features = detector.features(in: ciImage).compactMap { $0 as? CIQRCodeFeature }
        return features.compactMap { $0.messageString }.filter { !$0.isEmpty }
    }
}
