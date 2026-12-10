import AppKit
import CoreImage

public enum QrCodeGenerator {
    /// 整数倍缩放并保留四模块静区，避免二维码边缘插值产生模糊。
    public static func generate(url: String, size: Int = 512) -> NSImage? {
        guard !url.isEmpty, let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(url.utf8), forKey: "inputMessage"); filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let extent = output.extent.integral
        let factor = max(1, size / (Int(extent.width) + 8)); let quiet = 4 * factor
        let width = (Int(extent.width) + 8) * factor
        let context = CIContext(options: [.useSoftwareRenderer: true])
        guard let code = context.createCGImage(output.transformed(by: CGAffineTransform(scaleX: CGFloat(factor), y: CGFloat(factor))),
            from: CGRect(x: 0, y: 0, width: Int(extent.width) * factor, height: Int(extent.height) * factor)),
            let bitmap = CGContext(data: nil, width: width, height: width, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        bitmap.setFillColor(NSColor.white.cgColor); bitmap.fill(CGRect(x: 0, y: 0, width: width, height: width))
        bitmap.interpolationQuality = .none
        bitmap.draw(code, in: CGRect(x: quiet, y: quiet, width: code.width, height: code.height))
        guard let image = bitmap.makeImage() else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: width, height: width))
    }
}
