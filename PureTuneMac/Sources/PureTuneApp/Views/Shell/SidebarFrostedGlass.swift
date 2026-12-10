import AppKit
import SwiftUI

/// 侧边栏纯净悬浮卡片材质：
/// - 浅色主题：采用高纯度清透瓷白/素纸白浮岛（避免 macOS 系统材质自带的灰底把白色侧栏染成脏灰色）；
/// - 深色主题：采用窗口内 (.withinWindow) 柔焦毛玻璃叠合主题黑曜染色，流光沉浸模式下仅保留极克制氛围微光。
struct SidebarFrostedGlass: View {
    let theme: ThemeTokens
    let coverImage: NSImage?
    @Environment(\.shellReduceTransparency) private var reduceTransparency
    @Environment(\.shellIncreaseContrast) private var increaseContrast

    private var solidSurface: Bool { reduceTransparency || increaseContrast }
    private let radius: CGFloat = 22

    private var lightCardFill: Color {
        switch theme.preset {
        case .warmSand:
            return Color.hex(0xF5F3EE)
        default:
            return Color.hex(0xF8F8FA)
        }
    }

    var body: some View {
        ZStack {
            if solidSurface {
                theme.isLight ? Color.white : theme.shellStart
            } else if theme.isLight {
                lightCardFill
            } else {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(.ultraThinMaterial)

                if theme.preset == .dynamic, let coverImage {
                    GeometryReader { geometry in
                        Image(nsImage: coverImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped()
                            .blur(radius: 40, opaque: true)
                            .saturation(1.15)
                            .opacity(0.15)
                    }
                }

                theme.sidebarGlassTint
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(
                    increaseContrast ? theme.textPrimary.opacity(0.45) : theme.border,
                    lineWidth: 1
                )
        }
        .shadow(color: .black.opacity(theme.isLight ? 0.06 : 0.24), radius: 20, x: 0, y: 6)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
