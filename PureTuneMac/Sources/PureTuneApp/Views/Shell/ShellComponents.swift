import SwiftUI
import PureTuneCore

/// 主壳统一的封面尺寸与解码比例，避免列表滚动时解码原始大图。
struct ShellArtwork: View {
    let url: String
    let size: CGFloat
    let vm: PlayerViewModel
    var radius: CGFloat = 9

    var body: some View {
        CachedAsyncImage(url: url, decodeSize: Int(size * 2), cache: vm.imageCache) {
            ZStack {
                LinearGradient(colors: [vm.theme.accentSoft, vm.theme.surface], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note").font(.system(size: max(12, size * 0.25)))
                    .foregroundStyle(vm.theme.textSecondary)
            }
        }
        .id(url)
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct ShellIconButton: View {
    let symbol: String
    let label: String
    var tint: Color = .primary
    var size: CGFloat = 30
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(ShellPressStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}

struct ShellPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.65 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
    }
}

struct ShellPillButton: View {
    let title: String
    let symbol: String
    let theme: ThemeTokens
    var prominent = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 16).frame(height: 32)
                .foregroundStyle(prominent ? Color.white : theme.textPrimary)
                .background(prominent ? theme.accent : theme.surface, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(ShellPressStyle())
    }
}

struct ShellGlass: ViewModifier {
    let tint: Color
    let border: Color
    let radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background {
                if reduceTransparency {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(colorScheme == .light ? Color.white : Color.black)
                        .overlay {
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .fill(tint)
                        }
                } else if colorScheme == .light {
                    // 浅色主题不使用带冷灰底的 .ultraThinMaterial，保持清透骨瓷白质感
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(Color.white.opacity(0.94))
                        .overlay {
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .fill(tint)
                        }
                } else {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay {
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .fill(tint)
                        }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(border, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(colorScheme == .light ? 0.075 : 0.22), radius: 20, x: 0, y: 8)
    }
}

struct ShellEmptyState: View {
    let symbol: String
    let title: String
    var detail: String = ""

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 28, weight: .light))
            Text(title).font(.system(size: 14, weight: .medium))
            if !detail.isEmpty { Text(detail).font(.caption).multilineTextAlignment(.center) }
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity).padding(.vertical, 36)
        .accessibilityElement(children: .combine)
    }
}

/// 动画仅在实际播放且可见时刷新，系统减少动态效果时保留静态播放标识。
struct ShellEqualizer: View {
    var playing: Bool
    var tint: Color = ThemeTokens.brandCrimson
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !playing || reduceMotion)) { context in
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<3) { index in
                    let phase = context.date.timeIntervalSinceReferenceDate * 5 + Double(index) * 1.8
                    let height = playing && !reduceMotion ? 5 + (sin(phase) + 1) * 5 : Double(6 + index * 3)
                    Capsule().fill(tint).frame(width: 3, height: height)
                }
            }
            .frame(width: 18, height: 18)
        }
        .accessibilityLabel(playing ? "正在播放" : "当前曲目已暂停")
    }
}

struct ShellArtistLinks: View {
    let track: TrackItem
    let vm: PlayerViewModel

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(track.artistList.enumerated()), id: \.offset) { index, artist in
                if index > 0 { Text("/").foregroundStyle(vm.theme.textSecondary) }
                Button(artist.name) {
                    vm.openArtist(id: artist.id, externalId: artist.externalId, name: artist.name, source: track.source)
                }
                .buttonStyle(.plain)
                .help("查看 \(artist.name) 的主页")
            }
        }
        .lineLimit(1).foregroundStyle(vm.theme.textSecondary)
    }
}

struct ShellCompactTrack: View {
    let track: TrackItem
    let vm: PlayerViewModel
    var rank: Int? = nil
    var action: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 10) {
            if let rank {
                Text(String(format: "%02d", rank)).monospacedDigit()
                    .foregroundStyle(vm.theme.textSecondary).frame(width: 20)
            }
            ShellArtwork(url: track.thumbCoverUrl, size: 44, vm: vm)
            VStack(alignment: .leading, spacing: 4) {
                Text(track.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                ShellArtistLinks(track: track, vm: vm).font(.system(size: 11))
            }
            Spacer(minLength: 0)
            ShellIconButton(symbol: "play.fill", label: "播放 \(track.name)", tint: vm.theme.accent, action: action)
        }
        .padding(8)
        .background(hovered ? vm.theme.hover : Color.clear, in: RoundedRectangle(cornerRadius: 12))
        .onHover { hovered = $0 }
    }
}

func shellTimeText(_ value: TimeInterval) -> String {
    let seconds = value.isFinite ? Int(max(0, min(value, 359999))) : 0
    if seconds >= 3600 { return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60) }
    return String(format: "%02d:%02d", seconds / 60, seconds % 60)
}
