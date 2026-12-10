import AppKit
import Foundation

public enum ColorExtractor {
    public static func extract(_ image: NSImage?) -> AmbientPalette {
        guard let image, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return AmbientPalette() }
        return extract(cgImage: cg)
    }
    public static func extract(cgImage: CGImage?) -> AmbientPalette {
        guard let cgImage else { return AmbientPalette() }
        var pixels = [UInt8](repeating: 0, count: 24 * 24 * 4)
        let rendered = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 96,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high; context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 24, height: 24)); return true
        }
        guard rendered else { return AmbientPalette() }
        var buckets = Array(repeating: (r: 0.0, g: 0.0, b: 0.0, weight: 0.0), count: 12)
        var total = (r: 0.0, g: 0.0, b: 0.0)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]), g = Double(pixels[i + 1]), b = Double(pixels[i + 2])
            total.r += r; total.g += g; total.b += b
            let (h, s, l) = rgbToHsl(r, g, b)
            if l < 0.08 || l > 0.92 { continue }
            let bin = Int(h / 30) % 12; let weight = (s * 2.2 + 0.15) * (1 - abs(l - 0.45))
            buckets[bin].r += r * weight; buckets[bin].g += g * weight; buckets[bin].b += b * weight; buckets[bin].weight += weight
        }
        let top = buckets.indices.filter { buckets[$0].weight > 0.1 }.sorted {
            buckets[$0].weight == buckets[$1].weight ? $0 < $1 : buckets[$0].weight > buckets[$1].weight
        }
        func tunedBin(_ index: Int, _ lightness: Double, _ saturation: Double) -> RGBAColor {
            let b = buckets[index]; return tune(b.r / b.weight, b.g / b.weight, b.b / b.weight, targetL: lightness, minS: saturation)
        }
        let primary = top.first.map { tunedBin($0, 0.34, 0.42) } ?? tune(total.r / 576, total.g / 576, total.b / 576, targetL: 0.30, minS: 0.30)
        let secondary: RGBAColor
        if top.count > 1 {
            let second = top.dropFirst().first { let d = abs($0 - top[0]); return min(d, 12 - d) >= 2 } ?? top[1]
            secondary = tunedBin(second, 0.28, 0.38)
        } else { secondary = shift(primary, degrees: 35, lightness: 0.26) }
        let accent = top.count > 2 ? tunedBin(top[2], 0.38, 0.50) : shift(primary, degrees: -40, lightness: 0.36)
        let deep = RGBAColor(r: UInt8(clamp(primary.red * 255 * 0.22 + 8, 8, 36)),
            g: UInt8(clamp(primary.green * 255 * 0.22 + 8, 8, 36)), b: UInt8(clamp(primary.blue * 255 * 0.22 + 12, 10, 42)))
        return AmbientPalette(primary: primary, secondary: secondary, accent: accent, deepBase: deep)
    }
    private static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double { min(high, max(low, value)) }
    private static func tune(_ r: Double, _ g: Double, _ b: Double, targetL: Double, minS: Double) -> RGBAColor {
        let (h, s, l) = rgbToHsl(r, g, b)
        return hslToRgb(h, clamp(max(s * 1.28, minS), 0.32, 0.85), clamp(l * 0.35 + targetL * 0.65, 0.22, 0.52))
    }
    private static func shift(_ color: RGBAColor, degrees: Double, lightness: Double) -> RGBAColor {
        let (h, s, _) = rgbToHsl(color.red * 255, color.green * 255, color.blue * 255)
        return hslToRgb((h + degrees + 360).truncatingRemainder(dividingBy: 360), clamp(s, 0.30, 0.72), lightness)
    }
    private static func rgbToHsl(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let r = r / 255, g = g / 255, b = b / 255
        let high = max(r, g, b), low = min(r, g, b), l = (high + low) / 2, d = high - low
        if abs(d) < 0.0001 { return (0, 0, l) }
        let s = l > 0.5 ? d / (2 - high - low) : d / (high + low)
        let h = high == r ? (g - b) / d + (g < b ? 6 : 0) : high == g ? (b - r) / d + 2 : (r - g) / d + 4
        return (h * 60, s, l)
    }
    private static func hslToRgb(_ h: Double, _ s: Double, _ l: Double) -> RGBAColor {
        let c = (1 - abs(2 * l - 1)) * s
        let x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1)); let m = l - c / 2
        let rgb: (Double, Double, Double)
        switch h {
        case ..<60: rgb = (c, x, 0)
        case ..<120: rgb = (x, c, 0)
        case ..<180: rgb = (0, c, x)
        case ..<240: rgb = (0, x, c)
        case ..<300: rgb = (x, 0, c)
        default: rgb = (c, 0, x)
        }
        return RGBAColor(r: UInt8(clamp((rgb.0 + m) * 255, 0, 255)), g: UInt8(clamp((rgb.1 + m) * 255, 0, 255)), b: UInt8(clamp((rgb.2 + m) * 255, 0, 255)))
    }
}

extension RGBAColor {
    public var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}
