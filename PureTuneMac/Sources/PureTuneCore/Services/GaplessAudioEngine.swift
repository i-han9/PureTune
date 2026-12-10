import Foundation
import AVFoundation

@MainActor
public final class GaplessAudioEngine {
    public enum FadeCurve: String, Codable, Sendable { case linear, exponential }
    public private(set) var currentTrack: TrackItem?
    public private(set) var queue: [TrackItem] = []
    public private(set) var isPlaying = false
    public private(set) var isFadingOut = false
    public private(set) var peakLevel = 0.0
    public private(set) var currentURL: URL?
    public var pauseFadeMs = 650
    public var fadeCurve: FadeCurve = .exponential
    public var quality: AudioQuality = .exHigh
    public var mode: PlayMode = .sequential { didSet { if mode != oldValue { clearPreload() } } }
    public var volume: Double {
        get { targetVolume }
        set { targetVolume = min(1, max(0, newValue)); if !isFadingOut && fadeTask == nil { player.volume = Float(targetVolume) } }
    }
    public var isMuted: Bool { get { player.isMuted } set { player.isMuted = newValue } }
    public var position: TimeInterval { let value = player.currentTime().seconds; return value.isFinite ? max(0, value) : 0 }
    public var duration: TimeInterval {
        let value = player.currentItem?.duration.seconds ?? 0
        return value.isFinite && value > 0 ? value : Double(currentTrack?.durationMs ?? 0) / 1000
    }
    public var remainingCount: Int { guard let index = currentIndex else { return 0 }; return max(0, queue.count - index - 1) }
    public var onTrackChanged: ((TrackItem) -> Void)?
    public var onTrackFinished: ((TrackItem, Int) -> Void)?
    public var onPlayStateChanged: ((Bool) -> Void)?
    public var onPositionUpdated: ((TimeInterval, TimeInterval) -> Void)?
    public var onPeakUpdated: ((Double) -> Void)?
    public var onPlaybackError: ((Error) -> Void)?
    public var onRequestNextPrefetch: ((TrackItem) -> Void)?
    public var onRequestPlayTrack: ((TrackItem) -> Void)?
    public var onGaplessTrackAdvanced: ((TrackItem) -> Void)?
    /// 可由 UI 注入对应音源客户端下载器；默认实现同样使用官方地址和正确 Referer。
    public var downloadFallback: (@Sendable (TrackItem, URL) async throws -> URL)?

    private let player = AVQueuePlayer()
    private let paths: AppPaths
    private let transport: any HTTPTransport
    private var targetVolume = 0.75
    private var generation = 0
    private var preloadGeneration = 0
    private var fadeGeneration = 0
    private var fadeTask: Task<Void, Never>?
    private var recoveryTask: Task<Void, Never>?
    private var itemObservation: NSKeyValueObservation?
    private let observations = AudioObservationLifetime()
    private var entries: [ObjectIdentifier: Entry] = [:]
    private var statusObservations: [ObjectIdentifier: NSKeyValueObservation] = [:]
    private var activeItem: AVPlayerItem?
    private var prefetchTriggered = false
    private var backgroundMode = false
    private var keepLyricTicks = false
    private var lastUIUpdate = Date.distantPast
    private var pendingShuffle: String?
    private var currentIndex: Int? { guard let track = currentTrack else { return nil }; return queue.firstIndex { $0.identity == track.identity } }
    private struct Entry { var track: TrackItem; var url: URL; var originalURL: URL; var recovered: Bool }

    public init(paths: AppPaths = AppPaths(), transport: any HTTPTransport = URLSessionTransport()) {
        self.paths = paths; self.transport = transport
        player.volume = Float(targetVolume); player.automaticallyWaitsToMinimizeStalling = true
        player.actionAtItemEnd = .advance
        observations.player = player
        installTick(interval: 0.05)
        itemObservation = player.observe(\.currentItem, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.synchronizeCurrentItem() }
        }
        let center = NotificationCenter.default
        observations.tokens.append(center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] note in
            guard let item = note.object as? AVPlayerItem else { return }
            Task { @MainActor [weak self] in self?.didEnd(item) }
        })
        observations.tokens.append(center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: nil, queue: .main) { [weak self] note in
            guard let item = note.object as? AVPlayerItem else { return }
            Task { @MainActor [weak self] in self?.recover(item) }
        })
    }
    public func setQueueAndSelect(_ tracks: [TrackItem], selected: TrackItem) {
        clearPreload(); pendingShuffle = nil
        queue = tracks
        if !queue.contains(where: { $0.identity == selected.identity }) { queue.append(selected) }
        // 仅选择队列，不提前宣告底层音频已经切换。
        if currentTrack == nil { currentTrack = selected }
    }
    public func appendToQueue(_ tracks: [TrackItem]) {
        var seen = Set(queue.map(\.identity))
        queue += tracks.filter { seen.insert($0.identity).inserted }
    }
    public func peekNextTrack() -> TrackItem? {
        guard let index = currentIndex, !queue.isEmpty else { return nil }
        if mode == .singleLoop { return currentTrack }
        if mode == .shuffle && queue.count > 1 {
            if let pendingShuffle, let track = queue.first(where: { $0.identity == pendingShuffle }) { return track }
            let choices = queue.filter { $0.identity != currentTrack?.identity }
            let choice = choices.randomElement(); pendingShuffle = choice?.identity; return choice
        }
        return queue[(index + 1) % queue.count]
    }
    public func getNextTrack(manual: Bool = false) -> TrackItem? {
        if manual && mode == .singleLoop, let index = currentIndex, !queue.isEmpty { return queue[(index + 1) % queue.count] }
        return peekNextTrack()
    }
    public func getPreviousTrack() -> TrackItem? {
        guard let index = currentIndex, !queue.isEmpty else { return nil }
        if mode == .shuffle && queue.count > 1 { return queue.filter { $0.identity != currentTrack?.identity }.randomElement() }
        return queue[(index - 1 + queue.count) % queue.count]
    }
    @discardableResult
    public func cyclePlayMode() -> PlayMode {
        mode = mode == .sequential ? .singleLoop : mode == .singleLoop ? .shuffle : .sequential
        return mode
    }
    public func play(track: TrackItem, url: URL, startPosition: TimeInterval = 0, startPlaying: Bool = true, fadeInMs: Int = 0,
                     downloadFirst: Bool = false) async throws {
        generation += 1; let request = generation
        recoveryTask?.cancel(); recoveryTask = nil; cancelFade()
        do {
            let loaded = try await makeItem(track: track, url: url, downloadFirst: downloadFirst)
            guard generation == request, !Task.isCancelled else { release(loaded.1); throw CancellationError() }
            player.pause(); player.removeAllItems(); clearEntries()
            entries[ObjectIdentifier(loaded.0)] = loaded.1
            observeStatus(loaded.0)
            player.insert(loaded.0, after: nil)
            activeItem = loaded.0; currentTrack = track; currentURL = loaded.1.url
            if !queue.contains(where: { $0.identity == track.identity }) { queue.append(track) }
            prefetchTriggered = false; pendingShuffle = nil
            if startPosition > 0 { await player.seek(to: CMTime(seconds: max(0, startPosition), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
            guard generation == request, !Task.isCancelled else { throw CancellationError() }
            player.volume = fadeInMs > 0 ? 0 : Float(targetVolume)
            setPlaying(startPlaying); if startPlaying { player.play(); if fadeInMs > 0 { beginFade(to: targetVolume, milliseconds: fadeInMs, pauseAfter: false) } }
            markQueue(); onTrackChanged?(track); onPositionUpdated?(position, duration)
        } catch { if !(error is CancellationError) { onPlaybackError?(error) }; throw error }
    }
    public func prepareNext(track: TrackItem, url: URL, downloadFirst: Bool = false) async throws {
        clearPreload(); let request = preloadGeneration; let playingGeneration = generation
        prefetchTriggered = true
        guard let current = player.currentItem else { return }
        let loaded = try await makeItem(track: track, url: url, downloadFirst: downloadFirst)
        guard request == preloadGeneration, playingGeneration == generation, player.currentItem === current, !Task.isCancelled else {
            release(loaded.1); throw CancellationError()
        }
        guard player.canInsert(loaded.0, after: current) else { release(loaded.1); throw MusicAPIError.invalidResponse }
        entries[ObjectIdentifier(loaded.0)] = loaded.1
        observeStatus(loaded.0)
        player.insert(loaded.0, after: current)
    }
    public func hasPreloaded(track: TrackItem) -> Bool {
        player.items().dropFirst().contains { entries[ObjectIdentifier($0)]?.track.identity == track.identity }
    }
    public func clearPreload() {
        preloadGeneration += 1; prefetchTriggered = false; pendingShuffle = nil
        for item in player.items() where item !== player.currentItem {
            player.remove(item); statusObservations.removeValue(forKey: ObjectIdentifier(item))
            if let entry = entries.removeValue(forKey: ObjectIdentifier(item)) { release(entry) }
        }
    }
    public func pause() {
        guard player.currentItem != nil else { return }
        setPlaying(false)
        beginFade(to: 0, milliseconds: pauseFadeMs, pauseAfter: true)
    }
    public func resume(fadeInMs: Int = 220) {
        guard player.currentItem != nil else { if let currentTrack { onRequestPlayTrack?(currentTrack) }; return }
        cancelFade(); setPlaying(true); player.play()
        beginFade(to: targetVolume, milliseconds: fadeInMs, pauseAfter: false)
    }
    public func togglePlayPause() { if isPlaying { pause() } else { resume() } }
    public func seek(to seconds: TimeInterval) async {
        guard seconds.isFinite else { return }
        let target = max(0, duration > 0 ? min(duration, seconds) : seconds)
        await player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        onPositionUpdated?(position, duration)
    }
    public func stop() {
        generation += 1; preloadGeneration += 1
        recoveryTask?.cancel(); recoveryTask = nil; cancelFade(); player.pause(); player.removeAllItems(); clearEntries()
        activeItem = nil; currentTrack = nil; currentURL = nil; peakLevel = 0; prefetchTriggered = false
        setPlaying(false); markQueue(); onPositionUpdated?(0, 0)
    }
    public func setBackgroundMode(_ lowPower: Bool, keepLyricTicks: Bool = false) {
        backgroundMode = lowPower; self.keepLyricTicks = keepLyricTicks
        installTick(interval: lowPower ? (keepLyricTicks ? 0.15 : 1) : 0.05)
        if !lowPower { onPositionUpdated?(position, duration) }
    }
    private func installTick(interval: TimeInterval) {
        if let token = observations.timeObserver { player.removeTimeObserver(token) }
        observations.timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: interval, preferredTimescale: 600), queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
    }
    private func makeItem(track: TrackItem, url: URL, downloadFirst: Bool) async throws -> (AVPlayerItem, Entry) {
        var local = url; var recovered = false
        if downloadFirst && !url.isFileURL { local = try await download(track, url); recovered = true }
        StreamFileRegistry.shared.retain(local)
        do {
            var asset = AVURLAsset(url: local)
            do {
                guard try await asset.load(.isPlayable) else { throw MusicAPIError.noPlayableURL }
            } catch {
                try checkCancellation(error)
                guard !local.isFileURL else { throw error }
                StreamFileRegistry.shared.release(local)
                local = try await download(track, url); StreamFileRegistry.shared.retain(local); recovered = true
                asset = AVURLAsset(url: local)
                guard try await asset.load(.isPlayable) else { throw MusicAPIError.noPlayableURL }
            }
            try Task.checkCancellation()
            let item = AVPlayerItem(asset: asset); item.preferredForwardBufferDuration = 4
            return (item, Entry(track: track, url: local, originalURL: url, recovered: recovered))
        } catch { StreamFileRegistry.shared.release(local); throw error }
    }
    private func download(_ track: TrackItem, _ url: URL) async throws -> URL {
        if let downloadFallback { return try await downloadFallback(track, url) }
        if track.source == .qq { return try await QQMusicApiClient(paths: paths, transport: transport).downloadAudioToTempFile(url: url.absoluteString, songId: track.id) }
        return try await NeteaseApiClient(paths: paths, transport: transport).downloadAudioToTempFile(url: url.absoluteString, songId: track.id)
    }
    private func synchronizeCurrentItem() {
        guard let item = player.currentItem, item !== activeItem, let entry = entries[ObjectIdentifier(item)] else { return }
        let old = activeItem
        activeItem = item; currentTrack = entry.track; currentURL = entry.url; prefetchTriggered = false; pendingShuffle = nil
        if let old, let previous = entries.removeValue(forKey: ObjectIdentifier(old)) {
            statusObservations.removeValue(forKey: ObjectIdentifier(old))
            onTrackFinished?(previous.track, Int(max(0, old.duration.seconds.isFinite ? old.duration.seconds : Double(previous.track.durationMs) / 1000)))
            release(previous)
        }
        markQueue(); onTrackChanged?(entry.track); onGaplessTrackAdvanced?(entry.track); onPositionUpdated?(0, duration)
        if item.status == .failed { recover(item) }
    }
    private func observeStatus(_ item: AVPlayerItem) {
        statusObservations[ObjectIdentifier(item)] = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
            Task { @MainActor [weak self] in
                guard let self, observed.status == .failed else { return }
                self.recover(observed)
            }
        }
    }
    private func didEnd(_ item: AVPlayerItem) {
        guard let entry = entries[ObjectIdentifier(item)] else { return }
        if player.currentItem !== item && player.currentItem != nil { synchronizeCurrentItem(); return }
        if player.items().contains(where: { $0 !== item }) { return }
        entries.removeValue(forKey: ObjectIdentifier(item)); release(entry)
        statusObservations.removeValue(forKey: ObjectIdentifier(item))
        onTrackFinished?(entry.track, Int(max(0, Double(entry.track.durationMs) / 1000)))
        setPlaying(false); peakLevel = 0
        if let next = getNextTrack() { onRequestPlayTrack?(next) }
    }
    private func recover(_ item: AVPlayerItem) {
        guard item === player.currentItem, let entry = entries[ObjectIdentifier(item)], recoveryTask == nil else { return }
        guard !entry.recovered, !entry.url.isFileURL else { setPlaying(false); onPlaybackError?(item.error ?? MusicAPIError.noPlayableURL); return }
        let savedPosition = position, wasPlaying = isPlaying, request = generation
        recoveryTask = Task { [weak self] in
            guard let self else { return }
            do {
                let file = try await self.download(entry.track, entry.originalURL)
                guard self.generation == request, !Task.isCancelled else { return }
                self.recoveryTask = nil
                try await self.play(track: entry.track, url: file, startPosition: savedPosition, startPlaying: wasPlaying)
            } catch {
                if self.generation == request { self.recoveryTask = nil; self.setPlaying(false); if !(error is CancellationError) { self.onPlaybackError?(error) } }
            }
        }
    }
    private func tick() {
        synchronizeCurrentItem()
        if let item = player.currentItem, item.status == .failed { recover(item) }
        let pos = position, dur = duration
        if isPlaying && !prefetchTriggered && dur > 0 && dur - pos <= 15 && dur - pos > 0.5, let next = peekNextTrack() {
            prefetchTriggered = true; onRequestNextPrefetch?(next)
        }
        let interval = backgroundMode ? (keepLyricTicks ? 0.15 : 1.0) : 0.05
        guard Date().timeIntervalSince(lastUIUpdate) >= interval else { return }
        lastUIUpdate = Date()
        if !backgroundMode || keepLyricTicks { onPositionUpdated?(pos, dur) }
        // AVPlayer 不公开 PCM 电平，此值是低成本平滑模拟，仅用于界面律动。
        let moving = isPlaying && player.timeControlStatus == .playing && !isMuted
        let target = moving && !backgroundMode ? (0.32 + 0.20 * sin(pos * 7.3) + 0.12 * sin(pos * 13.7)) * Double(player.volume) : 0
        peakLevel += (max(0, target) - peakLevel) * 0.28
        onPeakUpdated?(peakLevel)
    }
    private func beginFade(to end: Double, milliseconds: Int, pauseAfter: Bool) {
        cancelFade(); isFadingOut = pauseAfter
        if milliseconds <= 0 {
            player.volume = Float(end); if pauseAfter { player.pause() }; isFadingOut = false; return
        }
        let token = fadeGeneration; let start = Double(player.volume); let duration = Double(milliseconds) / 1000
        let began = ContinuousClock.now; let curve = fadeCurve
        fadeTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(15)) } catch { return }
                guard let self, self.fadeGeneration == token else { return }
                let elapsed = began.duration(to: .now).components
                let progress = min(1, (Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18) / duration)
                let t = curve == .linear ? progress : pauseAfter ? 1 - pow(0.5 * (1 + cos(.pi * progress)), 1.5) : 0.5 * (1 - cos(.pi * progress))
                self.player.volume = Float(start + (end - start) * t)
                if progress >= 1 {
                    if pauseAfter { self.player.pause() }
                    self.isFadingOut = false; self.fadeTask = nil; return
                }
            }
        }
    }
    private func cancelFade() { fadeGeneration += 1; fadeTask?.cancel(); fadeTask = nil; isFadingOut = false }
    private func setPlaying(_ value: Bool) { if isPlaying != value { isPlaying = value; markQueue(); onPlayStateChanged?(value) } }
    private func markQueue() { for i in queue.indices { queue[i].isPlaying = isPlaying && queue[i].identity == currentTrack?.identity } }
    private func release(_ entry: Entry) { StreamFileRegistry.shared.release(entry.url) }
    private func clearEntries() { statusObservations.removeAll(); for entry in entries.values { release(entry) }; entries.removeAll() }
    deinit {
        player.pause()
        fadeTask?.cancel(); recoveryTask?.cancel()
        for entry in entries.values { StreamFileRegistry.shared.release(entry.url) }
    }
}

/// 观察者随生命周期销毁，不让通知中心或周期回调保活播放器。
private final class AudioObservationLifetime: @unchecked Sendable {
    var player: AVPlayer?
    var timeObserver: Any?
    var tokens: [NSObjectProtocol] = []
    deinit {
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        for token in tokens { NotificationCenter.default.removeObserver(token) }
        player?.pause()
    }
}
