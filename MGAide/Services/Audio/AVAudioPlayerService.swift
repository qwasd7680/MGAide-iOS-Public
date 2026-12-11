import AVFoundation
import Foundation
import MediaPlayer
import UIKit

final class AVAudioPlayerService: AudioPlayerServiceProtocol, ObservableObject {
    static let shared = AVAudioPlayerService()
    private typealias Observer = (state: ((Bool) -> Void)?, progress: ((Double, Double) -> Void)?, finish: (() -> Void)?)

    var onStateChange: ((Bool) -> Void)?
    var onProgress: ((Double, Double) -> Void)?
    var onItemDidFinish: (() -> Void)?

    private var observers: [UUID: Observer] = [:], itemObservers: [NSObjectProtocol] = [], sessionObservers: [NSObjectProtocol] = []
    private let observersLock = NSLock()
    private var player: AVPlayer?, timeObserverToken: Any?
    private var statusObservation: NSKeyValueObservation?, timeControlObservation: NSKeyValueObservation?
    private var lastTimeControlStatus: AVPlayer.TimeControlStatus?, nowPlayingInfo: [String: Any] = [:]
    private var pendingSeek: Double?
    private var cacheTask: Task<Void, Never>?, artworkTask: Task<Void, Never>?, durationTask: Task<Void, Never>?
    private var lastKnownDuration: Double = 0, nowPlayingProgressThrottle = NowPlayingProgressThrottle()
    private let durationLoader: (AVPlayerItem) async throws -> CMTime

    init(durationLoader: @escaping (AVPlayerItem) async throws -> CMTime = { try await $0.asset.load(.duration) }) {
        self.durationLoader = durationLoader
        withAudioSession { try $0.setCategory(.playback, mode: .default, options: []) }
        observeAudioSessionEvents()
        setupRemoteControls()
    }

    deinit {
        cacheTask?.cancel(); artworkTask?.cancel(); durationTask?.cancel()
        sessionObservers.forEach { NotificationCenter.default.removeObserver($0) }
        cleanupObservers()
    }

    @discardableResult
    func addObserver(onStateChange: ((Bool) -> Void)?, onProgress: ((Double, Double) -> Void)?,
                     onItemDidFinish: (() -> Void)?) -> UUID {
        let id = UUID()
        observersLock.lock(); observers[id] = (onStateChange, onProgress, onItemDidFinish); observersLock.unlock()
        return id
    }

    func removeObserver(_ id: UUID) { observersLock.lock(); observers.removeValue(forKey: id); observersLock.unlock() }

    func play(item: MusicItem, sourceURL: URL) {
        if sourceURL.isFileURL { play(url: sourceURL); return }
        if let file = SongPlaybackCache.localAudio(for: sourceURL) ?? MusicDownloadService.existingDownloadedFileURL(for: item) {
            play(url: file); return
        }
        play(url: sourceURL)
        guard UserDefaults.standard.object(forKey: SongPlaybackCache.automaticCachingKey) as? Bool ?? true else { return }
        let cacheURL = item.playbackURL ?? sourceURL
        cacheTask = Task { try? await SongPlaybackCache.shared.cacheWhilePlaying(item, source: cacheURL) }
    }

    func play(url: URL) {
        cacheTask?.cancel(); cacheTask = nil
        DiagnosticLogger.shared.record(.audioPrepare, metadata: .init(url: url))
        withAudioSession { try $0.setActive(true) }
        cleanupObservers(); lastKnownDuration = 0
        let item = AVPlayerItem(url: url), player = AVPlayer(playerItem: item)
        player.automaticallyWaitsToMinimizeStalling = true
        self.player = player
        attachObservers(to: player, item: item)
        player.play()
        durationTask = Task { [weak self] in await self?.publishDurationWhenReady(for: item) }
    }

    func pause() {
        cacheTask?.cancel(); cacheTask = nil
        player?.pause(); emitState(false); updateNowPlayingPlaybackRate(0)
    }

    func resume() {
        guard let player else { return }
        withAudioSession { try $0.setActive(true) }
        player.play()
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite, let player, let item = player.currentItem else { return }
        if item.status == .unknown { pendingSeek = seconds; return }
        guard item.status == .readyToPlay else { return }
        pendingSeek = nil
        let target = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak player] finished in
            DispatchQueue.main.async {
                guard finished, let self, let player, self.player === player else { return }
                self.updateNowPlayingProgress(current: self.currentElapsedSeconds(), total: self.lastKnownDuration)
            }
        }
    }

    func stop() {
        cacheTask?.cancel(); cacheTask = nil
        artworkTask?.cancel(); artworkTask = nil
        player?.pause(); cleanupObservers(); player = nil
        withAudioSession { try $0.setActive(false, options: [.notifyOthersOnDeactivation]) }
        emitState(false); emitProgress(current: 0, total: 0)
        nowPlayingInfo = [:]; MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func updateNowPlaying(title: String, artist: String, duration: Double, artworkURL: URL?) {
        artworkTask?.cancel(); artworkTask = nil
        nowPlayingProgressThrottle = NowPlayingProgressThrottle()
        nowPlayingInfo[MPMediaItemPropertyTitle] = title
        nowPlayingInfo[MPMediaItemPropertyArtist] = artist
        nowPlayingInfo[MPMediaItemPropertyPlaybackDuration] = duration > 0 ? duration : nil
        nowPlayingInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentElapsedSeconds()
        nowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying() ? 1.0 : 0.0
        if artworkURL == nil { nowPlayingInfo.removeValue(forKey: MPMediaItemPropertyArtwork) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlayingInfo

        guard let artworkURL else { return }
        artworkTask = Task { [weak self] in
            guard let self, let (data, _) = try? await URLSession.shared.data(from: artworkURL),
                  !Task.isCancelled, let image = UIImage(data: data) else { return }
            let square = centerCroppedSquareImage(from: image)
            let artwork = MPMediaItemArtwork(boundsSize: square.size) { _ in square }
            await MainActor.run {
                guard !Task.isCancelled else { return }
                self.nowPlayingInfo[MPMediaItemPropertyArtwork] = artwork
                MPNowPlayingInfoCenter.default().nowPlayingInfo = self.nowPlayingInfo
            }
        }
    }

    private func attachObservers(to player: AVPlayer, item: AVPlayerItem) {
        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self, self.player?.currentItem === item else { return }
                if item.status == .readyToPlay {
                    if let pos = self.pendingSeek { self.pendingSeek = nil; self.seek(to: pos) }
                    DiagnosticLogger.shared.record(.audioReady)
                    let duration = CMTimeGetSeconds(item.duration)
                    if duration.isFinite, duration > 0 { self.publishKnownDuration(duration) }
                } else if item.status == .failed { self.handlePlaybackFailure(item.error) }
            }
        }
        timeControlObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            DispatchQueue.main.async {
                guard let self, self.player === player else { return }
                if self.lastTimeControlStatus != player.timeControlStatus {
                    self.lastTimeControlStatus = player.timeControlStatus
                    if player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
                        let reason: Int = switch player.reasonForWaitingToPlay {
                        case .toMinimizeStalls: 1
                        case .evaluatingBufferingRate: 2
                        case .noItemToPlay: 3
                        default: 0
                        }
                        DiagnosticLogger.shared.record(.audioWaiting, level: .warning, metadata: .init(reasonCode: reason))
                    }
                }
                let playing = player.timeControlStatus == .playing
                self.emitState(playing); self.updateNowPlayingPlaybackRate(playing ? 1.0 : 0.0)
            }
        }
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { [weak self] time in
            guard let self, self.player === player, let item = player.currentItem else { return }
            let rawCurrent = CMTimeGetSeconds(time), rawTotal = CMTimeGetSeconds(item.duration)
            if rawTotal.isFinite, rawTotal > 0 { self.lastKnownDuration = rawTotal }
            let safe = rawCurrent.isFinite ? max(0, rawCurrent) : 0
            let total = (rawTotal.isFinite && rawTotal > 0) ? rawTotal : self.lastKnownDuration
            self.emitProgress(current: safe, total: total)
            self.updateNowPlayingProgress(current: safe, total: total, force: false)
        }
        let center = NotificationCenter.default
        itemObservers = [
            center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                guard let self, self.player?.currentItem === item else { return }
                self.emitState(false); self.updateNowPlayingPlaybackRate(0); self.emitFinish()
            },
            center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] note in
                guard self?.player?.currentItem === item else { return }
                self?.handlePlaybackFailure(note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)
            }
        ]
    }

    private func publishDurationWhenReady(for item: AVPlayerItem) async {
        do {
            let total = CMTimeGetSeconds(try await durationLoader(item))
            guard total.isFinite, total > 0 else { return }
            await MainActor.run { guard !Task.isCancelled, self.player?.currentItem === item else { return }; self.publishKnownDuration(total) }
        } catch {
            guard !Task.isCancelled else { return }
            DiagnosticLogger.shared.record(.audioDurationFailed, level: .warning, metadata: .init(error: error))
        }
    }

    private func publishKnownDuration(_ total: Double) {
        lastKnownDuration = total
        let current = currentElapsedSeconds()
        emitProgress(current: current, total: total)
        updateNowPlayingProgress(current: current, total: total)
    }

    private func handlePlaybackFailure(_ error: Error?) {
        cacheTask?.cancel(); cacheTask = nil
        DiagnosticLogger.shared.record(.audioFailed, level: .error, metadata: .init(error: error))
        emitState(false); updateNowPlayingPlaybackRate(0)
    }

    private func snapshotObservers() -> [Observer] { observersLock.lock(); defer { observersLock.unlock() }; return Array(observers.values) }
    private func emitState(_ playing: Bool) { onStateChange?(playing); snapshotObservers().forEach { $0.state?(playing) } }
    private func emitProgress(current: Double, total: Double) { onProgress?(current, total); snapshotObservers().forEach { $0.progress?(current, total) } }
    private func emitFinish() { onItemDidFinish?(); snapshotObservers().forEach { $0.finish?() } }

    private func cleanupObservers() {
        pendingSeek = nil; lastTimeControlStatus = nil; durationTask?.cancel(); durationTask = nil
        if let token = timeObserverToken { player?.removeTimeObserver(token); timeObserverToken = nil }
        statusObservation?.invalidate(); statusObservation = nil
        timeControlObservation?.invalidate(); timeControlObservation = nil
        itemObservers.forEach { NotificationCenter.default.removeObserver($0) }; itemObservers.removeAll()
    }

    private func observeAudioSessionEvents() {
        let center = NotificationCenter.default, session = AVAudioSession.sharedInstance()
        sessionObservers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { note in
                let reason = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.intValue
                DiagnosticLogger.shared.record(.audioInterrupted, level: .warning, metadata: .init(reasonCode: reason))
            },
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { note in
                let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.intValue
                for output in session.currentRoute.outputs {
                    let route: DiagnosticAudioRoute = switch output.portType {
                    case .builtInReceiver, .builtInSpeaker: .builtIn
                    case .headphones, .headsetMic: .headphones
                    case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE: .bluetooth
                    case .airPlay: .airPlay
                    case .carAudio: .car
                    default: .other
                    }
                    DiagnosticLogger.shared.record(.audioRouteChanged, metadata: .init(reasonCode: reason, audioRoute: route))
                }
            }
        ]
    }

    private func withAudioSession(_ action: (AVAudioSession) throws -> Void) {
        do { try action(AVAudioSession.sharedInstance()) }
        catch { DiagnosticLogger.shared.record(.audioSessionFailed, level: .error, metadata: .init(error: error)) }
    }

    private func centerCroppedSquareImage(from image: UIImage) -> UIImage {
        guard let cg = image.cgImage else { return image }
        let w = CGFloat(cg.width), h = CGFloat(cg.height), side = min(w, h)
        let rect = CGRect(x: (w - side) * 0.5, y: (h - side) * 0.5, width: side, height: side).integral
        return cg.cropping(to: rect).map { UIImage(cgImage: $0, scale: image.scale, orientation: image.imageOrientation) } ?? image
    }

    private func updateNowPlayingProgress(current: Double, total: Double, force: Bool = true) {
        guard nowPlayingProgressThrottle.shouldPublish(at: ProcessInfo.processInfo.systemUptime, force: force) else { return }
        if total > 0 { nowPlayingInfo[MPMediaItemPropertyPlaybackDuration] = total }
        nowPlayingInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(0, current)
        nowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying() ? 1.0 : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlayingInfo
    }

    private func updateNowPlayingPlaybackRate(_ rate: Double) {
        nowPlayingInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentElapsedSeconds()
        nowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate] = rate
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlayingInfo
    }

    private func currentElapsedSeconds() -> Double {
        guard let player else { return 0 }
        let c = CMTimeGetSeconds(player.currentTime()); return c.isFinite ? max(0, c) : 0
    }
    private func isPlaying() -> Bool { player?.timeControlStatus == .playing }

    private func setupRemoteControls() {
        let cc = MPRemoteCommandCenter.shared()
        cc.playCommand.addTarget { [weak self] _ in self?.resume(); return .success }
        cc.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        cc.togglePlayPauseCommand.addTarget { [weak self] _ in (self?.isPlaying() ?? false) ? self?.pause() : self?.resume(); return .success }
        cc.skipForwardCommand.preferredIntervals = [15]
        cc.skipForwardCommand.addTarget { [weak self] _ in guard let self else { return .commandFailed }; self.seek(to: self.currentElapsedSeconds() + 15); return .success }
        cc.skipBackwardCommand.preferredIntervals = [15]
        cc.skipBackwardCommand.addTarget { [weak self] _ in guard let self else { return .commandFailed }; self.seek(to: max(0, self.currentElapsedSeconds() - 15)); return .success }
        cc.nextTrackCommand.addTarget { [weak self] _ in self?.emitFinish(); return .success }
    }
}

struct NowPlayingProgressThrottle {
    private var lastPublication: TimeInterval?
    mutating func shouldPublish(at time: TimeInterval, force: Bool = false) -> Bool {
        if !force, let lastPublication, time - lastPublication < 1 { return false }
        lastPublication = time; return true
    }
}
