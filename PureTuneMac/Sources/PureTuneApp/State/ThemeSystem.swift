import SwiftUI
import AppKit
import PureTuneCore

/// PureTune 原版 6 套设计师主题精确色板系统（逐项对齐原仓 MainWindow.xaml.cs 配色矩阵）
public enum ThemePresetKey: String, CaseIterable, Identifiable, Sendable {
    case rosePaper = "RosePaper"
    case porcelain = "Porcelain"
    case warmSand = "WarmSand"
    case carbon = "Carbon"
    case pureBlack = "PureBlack"
    case dynamic = "Dynamic"

    public var id: String { rawValue }

    public static func normalize(_ raw: String) -> ThemePresetKey {
        switch raw {
        case "Porcelain": return .porcelain
        case "RosePaper", "PureWhite": return .rosePaper
        case "WarmSand": return .warmSand
        case "Carbon", "Obsidian", "Ocean", "Velvet": return .carbon
        case "PureBlack", "MidnightTeal", "Emerald": return .pureBlack
        case "Dynamic": return .dynamic
        default: return .rosePaper
        }
    }

    public var displayTitle: String {
        switch self {
        case .rosePaper: return "雅致红白"
        case .porcelain: return "极简纯白"
        case .warmSand: return "暖纸素白"
        case .carbon: return "石墨深灰"
        case .pureBlack: return "纯粹极黑"
        case .dynamic: return "流光沉浸"
        }
    }

    public var displaySubtitle: String {
        switch self {
        case .rosePaper: return "纯白 · 绯红"
        case .porcelain: return "纯白 · 克制蓝"
        case .warmSand: return "素白 · 琥珀"
        case .carbon: return "纯灰 · 亮蓝"
        case .pureBlack: return "纯黑 · 绯红"
        case .dynamic: return "随封面取色"
        }
    }

    public var statusSummary: String {
        "当前方案：\(displayTitle)（\(displaySubtitle)）"
    }
}

public struct ThemeTokens: Sendable {
    public let preset: ThemePresetKey
    public let isLight: Bool
    public let accent: Color
    public let accentSoft: Color
    public let shellStart: Color
    public let shellMid: Color
    public let shellEnd: Color
    public let sidebarGlassTint: Color
    public let playerPillGlassTint: Color
    public let playerPillBorder: Color
    public let queuePanelBg: Color
    public let settingsBg: Color
    public let settingsCard: Color
    public let textPrimary: Color
    public let textSecondary: Color
    public let iconFill: Color
    public let surface: Color
    public let border: Color
    public let hover: Color
    public let trackBg: Color
    public let dailyBannerBg1: Color
    public let dailyBannerBg2: Color
    public let dailyBannerBg3: Color
    public let dailyBannerOrb: Color
    public let dailyBannerWatermark: Color

    public static let brandCrimson = Color(red: 1.0, green: 0x37 / 255.0, blue: 0x5F / 255.0) // #FF375F

    public static func resolve(preset rawPreset: String, coverPalette: AmbientPalette) -> ThemeTokens {
        let key = ThemePresetKey.normalize(rawPreset)
        switch key {
        case .rosePaper:
            let acc = Color.hex(0xFA2D48)
            return ThemeTokens(
                preset: key, isLight: true,
                accent: acc, accentSoft: acc.opacity(0.085),
                shellStart: .white, shellMid: Color.hex(0xFDFDFE), shellEnd: Color.hex(0xFAFAFC),
                sidebarGlassTint: Color.hex(0xF8F8FA),
                playerPillGlassTint: Color.white.opacity(0.96),
                playerPillBorder: Color.black.opacity(0.08),
                queuePanelBg: Color.white.opacity(0.98),
                settingsBg: Color.white.opacity(0.99),
                settingsCard: Color.hex(0xF5F5F7),
                textPrimary: Color.hex(0x0D0D0F),
                textSecondary: Color.hex(0x737378),
                iconFill: Color.hex(0x18181B),
                surface: Color.black.opacity(0.045),
                border: Color.black.opacity(0.065),
                hover: Color.black.opacity(0.05),
                trackBg: Color.black.opacity(0.11),
                dailyBannerBg1: Color.hex(0xF6F6F8),
                dailyBannerBg2: Color.hex(0xF4F4F7),
                dailyBannerBg3: Color.hex(0xF2F2F6),
                dailyBannerOrb: acc.opacity(0.09),
                dailyBannerWatermark: Color.black.opacity(0.055)
            )
        case .porcelain:
            let acc = Color.hex(0x335EEA)
            return ThemeTokens(
                preset: key, isLight: true,
                accent: acc, accentSoft: acc.opacity(0.085),
                shellStart: .white, shellMid: Color.hex(0xFDFDFE), shellEnd: Color.hex(0xFAFAFC),
                sidebarGlassTint: Color.hex(0xF8F8FA),
                playerPillGlassTint: Color.white.opacity(0.96),
                playerPillBorder: Color.black.opacity(0.08),
                queuePanelBg: Color.white.opacity(0.98),
                settingsBg: Color.white.opacity(0.99),
                settingsCard: Color.hex(0xF5F5F7),
                textPrimary: Color.hex(0x0D0D0F),
                textSecondary: Color.hex(0x737378),
                iconFill: Color.hex(0x18181B),
                surface: Color.black.opacity(0.045),
                border: Color.black.opacity(0.065),
                hover: Color.black.opacity(0.05),
                trackBg: Color.black.opacity(0.11),
                dailyBannerBg1: Color.hex(0xF6F6F8),
                dailyBannerBg2: Color.hex(0xF4F4F7),
                dailyBannerBg3: Color.hex(0xF1F2F6),
                dailyBannerOrb: acc.opacity(0.095),
                dailyBannerWatermark: Color.black.opacity(0.055)
            )
        case .warmSand:
            let acc = Color.hex(0xB86B35)
            return ThemeTokens(
                preset: key, isLight: true,
                accent: acc, accentSoft: acc.opacity(0.085),
                shellStart: Color.hex(0xFCFBF8), shellMid: Color.hex(0xFBF9F6), shellEnd: Color.hex(0xF8F6F2),
                sidebarGlassTint: Color.hex(0xF5F3EE),
                playerPillGlassTint: Color.hex(0xFDFCF9).opacity(0.96),
                playerPillBorder: Color.hex(0x1C1814).opacity(0.085),
                queuePanelBg: Color.hex(0xFAF9F6).opacity(0.97),
                settingsBg: Color.hex(0xFAF9F6).opacity(0.99),
                settingsCard: Color.hex(0xF2F0EB),
                textPrimary: Color.hex(0x1C1B19),
                textSecondary: Color.hex(0x787570),
                iconFill: Color.hex(0x262421),
                surface: Color.black.opacity(0.05),
                border: Color.black.opacity(0.07),
                hover: Color.black.opacity(0.055),
                trackBg: Color.black.opacity(0.11),
                dailyBannerBg1: Color.hex(0xF3F1EC),
                dailyBannerBg2: Color.hex(0xF0EEE8),
                dailyBannerBg3: Color.hex(0xEDEAE4),
                dailyBannerOrb: acc.opacity(0.10),
                dailyBannerWatermark: Color.hex(0x1C1814).opacity(0.06)
            )
        case .carbon:
            let acc = Color.hex(0x4F75FF)
            return ThemeTokens(
                preset: key, isLight: false,
                accent: acc, accentSoft: acc.opacity(0.14),
                shellStart: Color.hex(0x1C1C1E), shellMid: Color.hex(0x1C1C1E), shellEnd: Color.hex(0x1C1C1E),
                sidebarGlassTint: Color.hex(0x222225).opacity(0.85),
                playerPillGlassTint: Color.hex(0x242427).opacity(0.87),
                playerPillBorder: Color.white.opacity(0.125),
                queuePanelBg: Color.hex(0x1E1E21).opacity(0.96),
                settingsBg: Color.hex(0x1C1C1E).opacity(0.98),
                settingsCard: Color.hex(0x262629),
                textPrimary: .white,
                textSecondary: Color.hex(0x98989D),
                iconFill: Color.hex(0xEBEBF0),
                surface: Color.white.opacity(0.07),
                border: Color.white.opacity(0.086),
                hover: Color.white.opacity(0.078),
                trackBg: Color.white.opacity(0.15),
                dailyBannerBg1: Color.hex(0x242427),
                dailyBannerBg2: Color.hex(0x212124),
                dailyBannerBg3: Color.hex(0x1E1E21),
                dailyBannerOrb: acc.opacity(0.135),
                dailyBannerWatermark: Color.white.opacity(0.085)
            )
        case .pureBlack:
            let acc = Color.hex(0xFA2D48)
            return ThemeTokens(
                preset: key, isLight: false,
                accent: acc, accentSoft: acc.opacity(0.14),
                shellStart: .black, shellMid: .black, shellEnd: .black,
                sidebarGlassTint: Color.hex(0x101012).opacity(0.86),
                playerPillGlassTint: Color.hex(0x121214).opacity(0.88),
                playerPillBorder: Color.white.opacity(0.14),
                queuePanelBg: Color.hex(0x0E0E10).opacity(0.965),
                settingsBg: Color.hex(0x0E0E10).opacity(0.99),
                settingsCard: Color.hex(0x161619),
                textPrimary: .white,
                textSecondary: Color.hex(0x98989D),
                iconFill: Color.hex(0xEBEBF0),
                surface: Color.white.opacity(0.07),
                border: Color.white.opacity(0.086),
                hover: Color.white.opacity(0.078),
                trackBg: Color.white.opacity(0.15),
                dailyBannerBg1: Color.hex(0x141416),
                dailyBannerBg2: Color.hex(0x101012),
                dailyBannerBg3: Color.hex(0x0D0D0F),
                dailyBannerOrb: acc.opacity(0.14),
                dailyBannerWatermark: Color.white.opacity(0.078)
            )
        case .dynamic:
            let acc = Color.hex(0xFA2D48)
            let p = coverPalette.primary
            let s = coverPalette.secondary
            let topR = min(72.0, max(12.0, (p.red * 255.0) * 0.36 + 10.0)) / 255.0
            let topG = min(72.0, max(12.0, (p.green * 255.0) * 0.36 + 10.0)) / 255.0
            let topB = min(78.0, max(12.0, (p.blue * 255.0) * 0.36 + 12.0)) / 255.0
            let midR = min(44.0, max(10.0, (s.red * 255.0) * 0.22 + 8.0)) / 255.0
            let midG = min(44.0, max(10.0, (s.green * 255.0) * 0.22 + 8.0)) / 255.0
            let midB = min(48.0, max(10.0, (s.blue * 255.0) * 0.22 + 10.0)) / 255.0
            let orbColor = p.swiftUIColor
            return ThemeTokens(
                preset: key, isLight: false,
                accent: acc, accentSoft: acc.opacity(0.14),
                shellStart: Color(red: topR, green: topG, blue: topB),
                shellMid: Color(red: midR, green: midG, blue: midB),
                shellEnd: Color.hex(0x0E0E10),
                sidebarGlassTint: Color.hex(0x16161A).opacity(0.72),
                playerPillGlassTint: Color.hex(0x18181C).opacity(0.70),
                playerPillBorder: Color.white.opacity(0.20),
                queuePanelBg: Color.hex(0x141418).opacity(0.93),
                settingsBg: Color.hex(0x1C1C1E).opacity(0.98),
                settingsCard: Color.hex(0x262629),
                textPrimary: .white,
                textSecondary: Color.hex(0x98989D),
                iconFill: Color.hex(0xEBEBF0),
                surface: Color.white.opacity(0.07),
                border: Color.white.opacity(0.086),
                hover: Color.white.opacity(0.078),
                trackBg: Color.white.opacity(0.15),
                dailyBannerBg1: Color.hex(0x1E1E26),
                dailyBannerBg2: Color.hex(0x181820),
                dailyBannerBg3: Color.hex(0x14141A),
                dailyBannerOrb: orbColor.opacity(0.22),
                dailyBannerWatermark: Color.white.opacity(0.095)
            )
        }
    }
}

public extension RGBAColor {
    var swiftUIColor: Color {
        Color(red: red, green: green, blue: blue, opacity: alpha)
    }
}

public extension Color {
    static func hex(_ value: UInt32, alpha: Double = 1.0) -> Color {
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b, opacity: alpha)
    }
}
