import AVFoundation
import Combine
import Foundation
import UIKit

/// Owns one recorder and one voice player; never deactivates shared AVAudioSession.
@MainActor
final class RadarChatAudioController: NSObject, ObservableObject, AVAudioRecorderDelegate, AVAudioPlayerDelegate {
	@Published private(set) var isRecording = false
	@Published private(set) var recordingDuration: TimeInterval = 0
	@Published private(set) var isRequestingPermission = false
	@Published private(set) var playingMessageID: UUID?
	@Published private(set) var playbackProgress = 0.0
	var onRecordingReady: ((Data, Int) -> Void)?
	var onError: ((String) -> Void)?

	private static let maxDuration: TimeInterval = 240, maxBytes = 1_100_000
	private var recorder: AVAudioRecorder?
	private var recordingURL: URL?
	private var recordingStartedAt: TimeInterval?
	private var player: AVAudioPlayer?
	private var permissionRequestID: UUID?
	private var progressTimer: Timer?
	private var observers: [NSObjectProtocol] = []
	private var lease: AudioSessionLease?

	override init() {
		super.init()
		let nc = NotificationCenter.default
		for name in [UIApplication.didEnterBackgroundNotification, AVAudioSession.mediaServicesWereResetNotification, AVAudioSession.interruptionNotification] {
			observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
				if name == AVAudioSession.interruptionNotification,
				   (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init(rawValue:)) != .began { return }
				Task { @MainActor [weak self] in self?.stopAll() }
			})
		}
	}

	deinit {
		observers.forEach(NotificationCenter.default.removeObserver); progressTimer?.invalidate()
		recorder?.delegate = nil; recorder?.stop(); player?.delegate = nil; player?.stop()
		if let recordingURL { try? FileManager.default.removeItem(at: recordingURL) }
		lease?.restore()
	}

	func startRecording() {
		guard !isRecording, !isRequestingPermission, UIApplication.shared.applicationState != .background else { return }
		stopPlayback()
		let reqID = UUID(); permissionRequestID = reqID; isRequestingPermission = true
		AVAudioApplication.requestRecordPermission { [weak self] allowed in
			Task { @MainActor [weak self] in
				guard let self, self.permissionRequestID == reqID else { return }
				self.clearPermission()
				guard UIApplication.shared.applicationState != .background else { return }
				guard allowed else { self.onError?("请在系统设置中允许麦克风访问"); return }
				self.beginRecording()
			}
		}
	}

	func stopRecording() { clearPermission(); if isRecording { finishRecording(successfully: true) } }
	func cancelRecording() { clearPermission(); if let url = resetRecorder() { try? FileManager.default.removeItem(at: url) }; releaseIfIdle() }
	func stopAll() { cancelRecording(); stopPlayback() }
	func cleanup() { stopAll(); onRecordingReady = nil; onError = nil }

	func togglePlayback(url: URL, id: UUID) {
		let wasPlaying = playingMessageID == id
		stopAll()
		guard !wasPlaying, UIApplication.shared.applicationState != .background else { return }
		do {
			guard url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileReadNoSuchFile) }
			let audio = try AVAudioPlayer(contentsOf: url)
			audio.delegate = self
			try activateSession(.playback, options: [])
			guard audio.prepareToPlay(), audio.play() else { throw CocoaError(.fileReadCorruptFile) }
			player = audio; playingMessageID = id; playbackProgress = 0
			startTimer()
		} catch { stopPlayback(); onError?("无法播放语音：\(error.localizedDescription)") }
	}

	private func beginRecording() {
		let url = FileManager.default.temporaryDirectory.appendingPathComponent("radar-voice-\(UUID().uuidString).m4a")
		recordingURL = url
		do {
			try activateSession(.playAndRecord, options: [.defaultToSpeaker])
			let audio = try AVAudioRecorder(url: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000])
			audio.delegate = self; recorder = audio
			guard audio.prepareToRecord(), audio.record(forDuration: Self.maxDuration) else { throw CocoaError(.fileWriteUnknown) }
			recordingStartedAt = ProcessInfo.processInfo.systemUptime; recordingDuration = 0; isRecording = true
			startTimer()
		} catch { cancelRecording(); onError?("无法录音：\(error.localizedDescription)") }
	}

	private func finishRecording(successfully: Bool) {
		guard recorder != nil else { return }
		let elapsed = elapsedDuration(), url = resetRecorder()
		releaseIfIdle()
		defer { if let url { try? FileManager.default.removeItem(at: url) } }
		guard UIApplication.shared.applicationState != .background else { return }
		guard successfully else { onError?("录音未能完成，请重试"); return }
		do {
			guard let url else { throw CocoaError(.fileReadNoSuchFile) }
			let data = try Data(contentsOf: url)
			guard !data.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
			guard data.count <= Self.maxBytes else { onError?("语音过长，请缩短后重试"); return }
			onRecordingReady?(data, max(1, min(Int(Self.maxDuration), Int(ceil(elapsed)))))
		} catch { onError?("无法读取录音：\(error.localizedDescription)") }
	}

	private func clearPermission() { permissionRequestID = nil; isRequestingPermission = false }
	private func resetRecorder() -> URL? {
		let url = recordingURL
		recorder?.delegate = nil; recorder?.stop(); recorder = nil
		recordingURL = nil; recordingStartedAt = nil; isRecording = false; recordingDuration = 0
		return url
	}
	private func stopPlayback() {
		player?.delegate = nil; player?.stop(); player = nil; playingMessageID = nil; playbackProgress = 0
		releaseIfIdle()
	}
	private func elapsedDuration() -> TimeInterval {
		min(Self.maxDuration, max(0, recordingStartedAt.map { ProcessInfo.processInfo.systemUptime - $0 } ?? recordingDuration, recorder?.currentTime ?? 0))
	}
	private func startTimer() {
		progressTimer?.invalidate()
		let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
			Task { @MainActor [weak self] in
				guard let self else { return }
				if self.isRecording {
					self.recordingDuration = self.elapsedDuration()
					if self.recordingDuration >= Self.maxDuration { self.stopRecording() }
				}
				if let p = self.player, p.duration > 0 { self.playbackProgress = min(1, max(0, p.currentTime / p.duration)) }
			}
		}
		progressTimer = timer
		RunLoop.main.add(timer, forMode: .common)
	}
	private func activateSession(_ category: AVAudioSession.Category, options: AVAudioSession.CategoryOptions) throws {
		let l = AudioSessionLease(); lease = l; try l.activate(category, options: options)
	}
	private func releaseIfIdle() {
		guard recorder == nil, player == nil else { return }
		progressTimer?.invalidate(); progressTimer = nil; lease?.restore(); lease = nil
	}

	nonisolated func audioRecorderDidFinishRecording(_ r: AVAudioRecorder, successfully flag: Bool) {
		Task { @MainActor [weak self] in if self?.recorder === r { self?.finishRecording(successfully: flag) } }
	}
	nonisolated func audioRecorderEncodeErrorDidOccur(_ r: AVAudioRecorder, error: Error?) {
		Task { @MainActor [weak self] in if self?.recorder === r { self?.cancelRecording(); self?.onError?("录音失败，请重试") } }
	}
	nonisolated func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
		Task { @MainActor [weak self] in if self?.player === p { self?.stopPlayback(); if !flag { self?.onError?("语音播放中断，请重试") } } }
	}
	nonisolated func audioPlayerDecodeErrorDidOccur(_ p: AVAudioPlayer, error: Error?) {
		Task { @MainActor [weak self] in if self?.player === p { self?.stopPlayback(); self?.onError?("语音文件无法播放") } }
	}
}

private final class AudioSessionLease {
	private typealias Snapshot = (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)
	private let session = AVAudioSession.sharedInstance()
	private let original: Snapshot
	private var installed: Snapshot?
	init() { original = (session.category, session.mode, session.categoryOptions) }
	deinit { restore() }
	func activate(_ category: AVAudioSession.Category, options: AVAudioSession.CategoryOptions) throws {
		try session.setCategory(category, mode: .default, options: options)
		installed = (session.category, session.mode, session.categoryOptions)
		try session.setActive(true)
	}
	func restore() {
		guard let installed else { return }
		self.installed = nil
		guard session.category == installed.0, session.mode == installed.1, session.categoryOptions == installed.2 else { return }
		try? session.setCategory(original.0, mode: original.1, options: original.2)
	}
}
