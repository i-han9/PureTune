import SwiftUI
import PureTuneCore

/// 音质名称与会员分级沿用双平台原版映射，实际播放权限由核心解析器决定。
struct QualitySelectorPopover: View {
    @ObservedObject var vm: PlayerViewModel
    var onSelect: () -> Void = {}

    private var source: MusicSource { vm.currentTrack?.source ?? vm.activeSource }
    private var qualities: [AudioQuality] {
        AudioQuality.allCases.reversed().filter { source != .qq || $0 != .higher }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(source == .qq ? "QQ 音乐官方音质" : "网易云音乐官方音质")
                .font(.system(size: 15, weight: .bold))
            Text("切换音质将保留当前播放位置")
                .font(.system(size: 11)).foregroundStyle(.secondary)
            Divider()
            ForEach(qualities, id: \.self) { quality in
                Button {
                    vm.switchAudioQuality(quality)
                    onSelect()
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(quality.displayName(for: source)).font(.system(size: 13, weight: .semibold))
                            Text(detail(quality)).font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let membership = membership(quality) {
                            Text(membership)
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 7).padding(.vertical, 4)
                                .foregroundStyle(Color.hex(0xE5B55C))
                                .background(Color.hex(0xE5B55C).opacity(0.12), in: Capsule())
                        }
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .opacity(vm.actualQuality == quality ? 1 : 0)
                    }
                    .padding(9)
                    .contentShape(Rectangle())
                    .background(.white.opacity(vm.actualQuality == quality ? 0.10 : 0.035), in: RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(vm.actualQuality == quality ? .isSelected : [])
            }
        }
        .padding(18).frame(width: 330)
        .preferredColorScheme(.dark)
    }

    private func membership(_ quality: AudioQuality) -> String? {
        switch quality {
        case .master, .spatial: return source == .qq ? "超级会员" : "SVIP"
        case .hiRes: return source == .qq ? "超级会员" : "VIP"
        case .lossless, .exHigh: return source == .qq ? "绿钻" : "VIP"
        default: return nil
        }
    }

    private func detail(_ quality: AudioQuality) -> String {
        switch quality {
        case .master: return source == .qq ? "神经网络重构 · 至高 192kHz/24bit" : "至高 192kHz/24bit 母带级还原"
        case .spatial: return source == .qq ? "全景空间环绕音效" : "空间立体声"
        case .hiRes: return "高解析度无损 · 至高 96kHz/24bit"
        case .lossless: return "CD 级 FLAC 无损音质"
        case .exHigh: return source == .qq ? "320kbps MP3 / 192k OGG" : "320kbps 高品质"
        case .higher: return "192kbps 清晰流畅"
        case .standard: return "128kbps 流畅省流"
        }
    }
}
