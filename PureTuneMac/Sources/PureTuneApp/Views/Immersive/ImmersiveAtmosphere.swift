import SwiftUI
import PureTuneCore

/// 静态分支完全移除时间线，避免低功耗模式下仍有逐帧动画回调。
struct ImmersiveAtmosphere: View {
    let palette: AmbientPalette
    let peak: Double
    let motionEnabled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var frozenTime = Date.timeIntervalSinceReferenceDate

    var body: some View {
        Group {
            if motionEnabled && !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                    field(time: context.date.timeIntervalSinceReferenceDate, level: min(1, max(0, peak)))
                }
            } else {
                field(time: frozenTime, level: 0)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: motionEnabled && !reduceMotion) { _, enabled in
            if !enabled { frozenTime = Date.timeIntervalSinceReferenceDate }
        }
    }

    private func field(time: Double, level: Double) -> some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                palette.deepBase.swiftUIColor
                ForEach(0..<4) { index in
                    let phase = Double(index) * 1.71
                    let drift = time / (19 + Double(index) * 4)
                    let colors = [palette.primary, palette.secondary, palette.accent, palette.primary]
                    let x = [0.20, 0.78, 0.65, 0.26][index] + sin(drift + phase) * 0.13
                    let y = [0.22, 0.28, 0.78, 0.85][index] + cos(drift * 0.83 + phase) * 0.14
                    let diameter = max(size.width, size.height) * (0.86 + sin(drift + phase) * 0.07 + level * 0.025)
                    Circle()
                        .fill(RadialGradient(colors: [colors[index].swiftUIColor.opacity(0.66), colors[index].swiftUIColor.opacity(0.22), .clear], center: .center, startRadius: 0, endRadius: diameter / 2))
                        .frame(width: diameter, height: diameter)
                        .position(x: size.width * x, y: size.height * y)
                }
                Rectangle().fill(RadialGradient(colors: [.clear, .black.opacity(0.56)], center: .center, startRadius: size.width * 0.18, endRadius: max(size.width, size.height) * 0.75))
                LinearGradient(colors: [.black.opacity(0.12), .clear, .black.opacity(0.28)], startPoint: .top, endPoint: .bottom)
            }
            .clipped()
        }
    }
}

/// 封面背光与封面共用色板，纯享状态只改变强度和尺寸。
struct BigCoverAura: View {
    let palette: AmbientPalette
    let focused: Bool

    var body: some View {
        GeometryReader { geometry in
            let radius = min(geometry.size.width, geometry.size.height) / 2
            ZStack {
                Circle().fill(RadialGradient(colors: [palette.primary.swiftUIColor.opacity(focused ? 0.85 : 0.50), .clear], center: .center, startRadius: 0, endRadius: radius))
                Circle().fill(RadialGradient(colors: [palette.accent.swiftUIColor.opacity(focused ? 0.48 : 0.24), .clear], center: .center, startRadius: 0, endRadius: radius))
                    .offset(x: radius * 0.25, y: radius * 0.20)
            }
        }
        .scaleEffect(focused ? 1.85 : 1.55)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
