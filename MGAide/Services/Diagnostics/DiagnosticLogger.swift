import Foundation

enum DiagnosticLevel: String, Codable, Sendable { case info, warning, error }
enum DiagnosticChannel: String, Codable, Sendable { case ble, udp, nsd }
enum DiagnosticState: String, Codable, Sendable { case stopped, starting, ready, unavailable, failed }
enum DiagnosticAudioRoute: String, Codable, Sendable { case builtIn, headphones, bluetooth, airPlay, car, other }

/// Event names are code-owned: callers cannot write user content into a log message.
enum DiagnosticEvent: String, Codable, Sendable {
	case appLaunched = "app.launched", appActive = "app.active", appBackground = "app.background", memoryWarning = "app.memory_warning"
	case networkRequest = "network.request", networkDecodingFailed = "network.decoding_failed", userCacheFallback = "network.cache_fallback"
	case audioPrepare = "audio.prepare", audioReady = "audio.ready", audioFailed = "audio.failed", audioWaiting = "audio.waiting"
	case audioInterrupted = "audio.interruption", audioRouteChanged = "audio.route_changed", audioSessionFailed = "audio.session_failed", audioDurationFailed = "audio.duration_failed"
	case materialLoaded = "material.loaded", materialLoadFailed = "material.load_failed", materialDownloaded = "material.downloaded", materialDownloadFailed = "material.download_failed", materialPreviewFailed = "material.preview_failed"
	case lyricsLoaded = "lyrics.loaded", lyricsFailed = "lyrics.failed"
	case bluetoothState = "bluetooth.state", bluetoothAdvertising = "bluetooth.advertising", bluetoothConnected = "bluetooth.connected", bluetoothDisconnected = "bluetooth.disconnected", bluetoothFailed = "bluetooth.failed", bluetoothCardSent = "bluetooth.card_sent", bluetoothCardReceived = "bluetooth.card_received"
	case radarStarted = "radar.started", radarStopped = "radar.stopped", radarChannelState = "radar.channel_state"
	case feedbackStarted = "feedback.started", feedbackSucceeded = "feedback.succeeded", feedbackFailed = "feedback.failed", feedbackReplyFailed = "feedback.reply_failed"
}

private enum DiagnosticHost: String, Codable, Sendable {
	case account = "2550505.com", localFile = "local_file", other

	init(from decoder: Decoder) throws {
		let storedValue = try decoder.singleValueContainer().decode(String.self)
		self = Self(rawValue: storedValue) ?? .other
	}

	init(url: URL) {
		if url.isFileURL { self = .localFile }
		else if url.host?.lowercased() == Self.account.rawValue { self = .account }
		else { self = .other }
	}
}

private enum DiagnosticErrorDomain: String, Codable, Sendable {
	case url = "NSURLErrorDomain", cocoa = "NSCocoaErrorDomain", avFoundation = "AVFoundationErrorDomain"
	case bluetooth = "CBErrorDomain", bluetoothATT = "CBATTErrorDomain", osStatus = "NSOSStatusErrorDomain", posix = "NSPOSIXErrorDomain"
	case decoding, cancellation, other
	init(error: Error) {
		if error is CancellationError { self = .cancellation }
		else if error is DecodingError { self = .decoding }
		else { self = Self(rawValue: (error as NSError).domain) ?? .other }
	}
}

/// No strings, dictionaries, NSError userInfo, paths, names, IDs or message bodies.
struct DiagnosticMetadata: Codable, Sendable {
	private var host: DiagnosticHost?, errorDomain: DiagnosticErrorDomain?
	private var errorCode: Int?, statusCode: Int?, durationMilliseconds: Int?, count: Int?, byteCount: Int?, reasonCode: Int?
	private var channel: DiagnosticChannel?, state: DiagnosticState?, audioRoute: DiagnosticAudioRoute?

	init(url: URL? = nil, statusCode: Int? = nil, duration: TimeInterval? = nil, error: Error? = nil,
		 count: Int? = nil, byteCount: Int? = nil, reasonCode: Int? = nil,
		 channel: DiagnosticChannel? = nil, state: DiagnosticState? = nil, audioRoute: DiagnosticAudioRoute? = nil) {
		host = url.map(DiagnosticHost.init)
		errorDomain = error.map(DiagnosticErrorDomain.init)
		errorCode = error.map { min(1_000_000, max(-1_000_000, ($0 as NSError).code)) }
		self.statusCode = statusCode.map { min(599, max(0, $0)) }
		if let duration, duration.isFinite { durationMilliseconds = Int(min(86_400_000, max(0, duration * 1_000))) }
		self.count = count.map { min(1_000_000, max(0, $0)) }
		self.byteCount = byteCount.map { min(1_000_000_000, max(0, $0)) }
		self.reasonCode = reasonCode.map { min(1_000, max(0, $0)) }
		self.channel = channel; self.state = state; self.audioRoute = audioRoute
	}

	fileprivate var text: String {
		[
			host.map { "host=\($0.rawValue)" }, statusCode.map { "status=\($0)" }, durationMilliseconds.map { "duration_ms=\($0)" },
			errorDomain.map { "error_domain=\($0.rawValue)" }, errorCode.map { "error_code=\($0)" }, count.map { "count=\($0)" },
			byteCount.map { "bytes=\($0)" }, reasonCode.map { "reason=\($0)" }, channel.map { "channel=\($0.rawValue)" },
			state.map { "state=\($0.rawValue)" }, audioRoute.map { "audio_route=\($0.rawValue)" }
		].compactMap { $0 }.joined(separator: " ")
	}
}

struct DiagnosticSnapshot: Sendable {
	let text: String, entryCount: Int, byteCount: Int, persistenceAvailable: Bool
}

final class DiagnosticLogger: @unchecked Sendable {
	static let shared = DiagnosticLogger(defaults: .standard)
	static let recordingPreferenceKey = "diagnostics.recordingEnabled"
	private struct Entry: Codable { let date: Date; let event: DiagnosticEvent; let level: DiagnosticLevel; let metadata: DiagnosticMetadata }

	private let queue = DispatchQueue(label: "com.mgaide.diagnostics", qos: .utility), preferenceLock = NSLock()
	private var enabled: Bool, entries: [Entry] = [], loaded = false, persistenceAvailable = true, directoryPrepared = false
	private var pendingPersist: DispatchWorkItem?
	private let defaults: UserDefaults?, directory: URL, fileURL: URL, maxEntries: Int, maxBytes: Int, maxAge: TimeInterval
	private let now: @Sendable () -> Date
	private let encoder: JSONEncoder = { let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]; return e }()
	private let isoFormatter = ISO8601DateFormatter()

	init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
			.appendingPathComponent("Diagnostics", isDirectory: true),
		 maxEntries: Int = 500, maxBytes: Int = 512 * 1024, maxAge: TimeInterval = 7 * 86_400,
		 defaults: UserDefaults? = nil, now: @escaping @Sendable () -> Date = { Date() }) {
		self.directory = directory; fileURL = directory.appendingPathComponent("events.json")
		self.maxEntries = min(500, max(1, maxEntries)); self.maxBytes = min(512 * 1024, max(1_024, maxBytes))
		self.maxAge = maxAge.isFinite ? min(7 * 86_400, max(0, maxAge)) : 7 * 86_400
		self.defaults = defaults; self.now = now
		enabled = defaults?.object(forKey: Self.recordingPreferenceKey) as? Bool ?? true
		queue.async { self.loadIfNeeded(); self.persist() }
	}

	var isEnabled: Bool { preferenceLock.lock(); defer { preferenceLock.unlock() }; return enabled }
	func setEnabled(_ enabled: Bool) {
		preferenceLock.lock(); self.enabled = enabled
		queue.async { self.defaults?.set(enabled, forKey: Self.recordingPreferenceKey) }
		preferenceLock.unlock()
	}

	func record(_ event: DiagnosticEvent, level: DiagnosticLevel = .info, metadata: DiagnosticMetadata = .init()) {
		guard isEnabled else { return }
		let date = now()
		queue.async {
			guard self.isEnabled else { return }
			self.loadIfNeeded()
			self.entries.append(Entry(date: date, event: event, level: level, metadata: metadata))
			if self.entries.count > self.maxEntries { self.entries.removeFirst(self.entries.count - self.maxEntries) }
			self.schedulePersist()
		}
	}

	func snapshot() async -> DiagnosticSnapshot {
		await withCheckedContinuation { continuation in
			queue.async {
				self.loadIfNeeded(); self.pendingPersist?.cancel(); self.pendingPersist = nil; self.persist()
				let lines = self.entries.map {
					"\(self.isoFormatter.string(from: $0.date)) [\($0.level.rawValue)] \($0.event.rawValue) \($0.metadata.text)".trimmingCharacters(in: .whitespaces)
				}
				let text = (["MGAide diagnostics — schema 1", "Only diagnostic events; no account, media, message or location content."] + lines).joined(separator: "\n")
				continuation.resume(returning: DiagnosticSnapshot(text: text, entryCount: self.entries.count,
					byteCount: text.utf8.count, persistenceAvailable: self.persistenceAvailable))
			}
		}
	}

	func clear() async throws {
		try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
			queue.async {
				self.pendingPersist?.cancel(); self.pendingPersist = nil
				do {
					if FileManager.default.fileExists(atPath: self.fileURL.path) { try FileManager.default.removeItem(at: self.fileURL) }
					self.entries.removeAll(); self.loaded = true; self.persistenceAvailable = true; continuation.resume()
				} catch { self.persistenceAvailable = false; continuation.resume(throwing: error) }
			}
		}
	}

	private func loadIfNeeded() {
		guard !loaded else { return }
		loaded = true
		guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
		do {
			let size = (try FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.intValue
			guard let size, size <= maxBytes else { try FileManager.default.removeItem(at: fileURL); return }
			entries = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: fileURL))
		} catch { entries = [] }
		prune()
	}

	private func prune() {
		let current = now(), cutoff = current.addingTimeInterval(-maxAge)
		entries.removeAll { $0.date < cutoff || $0.date > current.addingTimeInterval(60) }
		if entries.count > maxEntries { entries.removeFirst(entries.count - maxEntries) }
	}

	private func schedulePersist() {
		guard pendingPersist == nil else { return }
		let work = DispatchWorkItem { [weak self] in guard let self else { return }; self.pendingPersist = nil; self.persist() }
		pendingPersist = work; queue.asyncAfter(deadline: .now() + 0.25, execute: work)
	}

	private func persist() {
		prune()
		do {
			var data = try encoder.encode(entries)
			if data.count > maxBytes, !entries.isEmpty {
				var low = 1, high = entries.count, bestData = Data("[]".utf8), bestDrop = entries.count
				while low <= high {
					let mid = (low + high) >> 1
					let candidate = try encoder.encode(Array(entries[mid...]))
					if candidate.count <= maxBytes { bestData = candidate; bestDrop = mid; high = mid - 1 } else { low = mid + 1 }
				}
				entries.removeFirst(bestDrop); data = bestData
			}
			if !directoryPrepared {
				try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
				var excluded = directory, values = URLResourceValues(); values.isExcludedFromBackup = true
				try excluded.setResourceValues(values); directoryPrepared = true
			}
			#if os(iOS)
			try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
			#else
			try data.write(to: fileURL, options: .atomic)
			#endif
			persistenceAvailable = true
		} catch { persistenceAvailable = false }
	}
}
