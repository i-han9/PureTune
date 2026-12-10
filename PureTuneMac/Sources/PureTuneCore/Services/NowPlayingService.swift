import AppKit
import MediaPlayer

@MainActor
public final class NowPlayingService {
    public var onPlay: (() -> Void)?
    public var onPause: (() -> Void)?
    public var onTogglePlayPause: (() -> Void)?
    public var onPrevious: (() -> Void)?
    public var onNext: (() -> Void)?
    public var onSeek: ((TimeInterval) -> Void)?
    private let center: MPNowPlayingInfoCenter
    private let commands: MPRemoteCommandCenter
    private let targets = RemoteCommandLifetime()
    public init(center: MPNowPlayingInfoCenter = .default(), commands: MPRemoteCommandCenter = .shared()) {
        self.center = center; self.commands = commands
        bind(commands.playCommand) { [weak self] in self?.onPlay?() }
        bind(commands.pauseCommand) { [weak self] in self?.onPause?() }
        bind(commands.togglePlayPauseCommand) { [weak self] in self?.onTogglePlayPause?() }
        bind(commands.previousTrackCommand) { [weak self] in self?.onPrevious?() }
        bind(commands.nextTrackCommand) { [weak self] in self?.onNext?() }
        commands.changePlaybackPositionCommand.isEnabled = true
        let target = commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let seconds = event.positionTime
            Task { @MainActor [weak self] in self?.onSeek?(seconds) }
            return .success
        }
        targets.items.append((commands.changePlaybackPositionCommand, target))
    }
    public func update(track: TrackItem, position: TimeInterval, duration: TimeInterval? = nil, isPlaying: Bool, artwork: NSImage? = nil) {
        var info: [String: Any] = [MPMediaItemPropertyTitle: track.name, MPMediaItemPropertyArtist: track.artists,
            MPMediaItemPropertyAlbumTitle: track.album, MPMediaItemPropertyPlaybackDuration: duration ?? Double(track.durationMs) / 1000,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, position), MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0, MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyExternalContentIdentifier: track.identity]
        if let artwork { info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: artwork.size) { _ in artwork } }
        center.nowPlayingInfo = info; center.playbackState = isPlaying ? .playing : .paused
    }
    public func updateProgress(position: TimeInterval, isPlaying: Bool, rate: Double = 1) {
        guard var info = center.nowPlayingInfo else { return }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(0, position)
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? rate : 0.0
        center.nowPlayingInfo = info; center.playbackState = isPlaying ? .playing : .paused
    }
    public func clear() { center.nowPlayingInfo = nil; center.playbackState = .stopped }
    public func invalidate() { targets.clear(); clear() }
    private func bind(_ command: MPRemoteCommand, action: @escaping @MainActor @Sendable () -> Void) {
        command.isEnabled = true
        let target = command.addTarget { _ in Task { @MainActor in action() }; return .success }
        targets.items.append((command, target))
    }
}

private final class RemoteCommandLifetime: @unchecked Sendable {
    var items: [(MPRemoteCommand, Any)] = []
    func clear() { for (command, target) in items { command.removeTarget(target) }; items.removeAll() }
    deinit { clear() }
}
