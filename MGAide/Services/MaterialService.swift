import Foundation
import AVFoundation
import AlertKit

@MainActor
final class MaterialService: ObservableObject {
	static let shared = MaterialService()

	@Published var items: [MaterialItem] = []
	@Published var isLoading = false
	@Published private(set) var loadFailed = false
	@Published var downloadProgress: [Int: Double] = [:]
	@Published var downloadedFiles: Set<Int> = []
	@Published var previewingURL: String?
	@Published var previewProgress: Double = 0

	private var previewPlayer: AVPlayer?, previewObservers: [NSObjectProtocol] = []
	private var previewTimeObserver: Any?, previewStatusObservation: NSKeyValueObservation?
	private let notificationCenter: NotificationCenter
	private var loadedBaseURL: URL?

	init(notificationCenter: NotificationCenter = .default) { self.notificationCenter = notificationCenter }
	deinit {
		previewObservers.forEach { notificationCenter.removeObserver($0) }
		if let previewTimeObserver { previewPlayer?.removeTimeObserver(previewTimeObserver) }
		previewStatusObservation?.invalidate(); previewPlayer?.pause()
	}

	func load() async {
		let endpoints = ContentEndpoints.current
		if loadedBaseURL != endpoints?.baseURL { items.removeAll() }
		refreshDownloadedState()
		guard !isLoading, items.isEmpty else { return }
		isLoading = true; loadFailed = false; defer { isLoading = false }
		let start = ProcessInfo.processInfo.systemUptime; var statusCode: Int?
		do {
			guard let endpoints else { throw ContentEndpoints.ConfigurationError.missingBaseURL }
			let (data, response) = try await URLSession.shared.data(for: endpoints.request(for: .materialList))
			try Task.checkCancellation()
			guard ContentEndpoints.current?.baseURL == endpoints.baseURL else { return }
			statusCode = (response as? HTTPURLResponse)?.statusCode
			guard let statusCode, (200...299).contains(statusCode) else { throw URLError(.badServerResponse) }
			items = try JSONDecoder().decode([MaterialItem].self, from: data)
			loadedBaseURL = endpoints.baseURL
			log(.materialLoaded, url: endpoints.url(for: .materialList), status: statusCode, start: start, count: items.count)
			refreshDownloadedState()
		} catch {
			loadFailed = !Task.isCancelled
			log(.materialLoadFailed, level: .error, url: endpoints?.url(for: .materialList), status: statusCode, start: start, error: error)
		}
	}

	func download(_ item: MaterialItem) async {
		guard downloadProgress[item.index] == nil, let url = URL(string: item.url) else { return }
		downloadProgress[item.index] = 0
		let start = ProcessInfo.processInfo.systemUptime; var statusCode: Int?
		do {
			let delegate = DownloadProgressDelegate { [weak self] progress in
				Task { @MainActor in if let self, self.downloadProgress[item.index] != nil { self.downloadProgress[item.index] = progress } }
			}
			let (tempURL, response) = try await URLSession.shared.download(from: url, delegate: delegate)
			statusCode = (response as? HTTPURLResponse)?.statusCode
			guard let statusCode, 200..<300 ~= statusCode else { throw URLError(.badServerResponse) }
			let dest = fileURL(for: item)
			try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
			if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
			try FileManager.default.moveItem(at: tempURL, to: dest)
			log(.materialDownloaded, url: url, status: statusCode, start: start)
			downloadProgress[item.index] = nil; downloadedFiles.insert(item.index)
			AlertKitAPI.present(title: "「\(item.title)」下载成功", icon: .done, style: .iOS17AppleMusic, haptic: .success)
		} catch {
			log(.materialDownloadFailed, level: .error, url: url, status: statusCode, start: start, error: error)
			downloadProgress[item.index] = nil
			AlertKitAPI.present(title: "下载失败", icon: .error, style: .iOS17AppleMusic, haptic: .error)
		}
	}

	func isDownloaded(_ item: MaterialItem) -> Bool { downloadedFiles.contains(item.index) }
	func localURL(for item: MaterialItem) -> URL? { let u = fileURL(for: item); return FileManager.default.fileExists(atPath: u.path) ? u : nil }
	func togglePreview(_ item: MaterialItem) { previewingURL == item.url ? stopPreview() : playPreview(item) }
	func refreshDownloadedState() { downloadedFiles = Set(items.filter { localURL(for: $0) != nil }.map(\.index)) }

	func playPreview(_ item: MaterialItem) {
		stopPreview()
		guard let url = URL(string: item.url) else { return }
		let player = AVPlayer(url: url)
		previewPlayer = player; previewingURL = item.url; previewProgress = 0
		previewTimeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self, weak player] _ in
			Task { @MainActor [weak self, weak player] in
				guard let self, let player, self.previewPlayer === player, let current = player.currentItem else { return }
				let duration = CMTimeGetSeconds(current.duration)
				if duration.isFinite, duration > 0 { self.previewProgress = min(1.0, CMTimeGetSeconds(player.currentTime()) / duration) }
			}
		}
		previewObservers = [
			notificationCenter.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: player.currentItem, queue: .main) { [weak self, weak player] _ in
				Task { @MainActor [weak self, weak player] in if let self, let player, self.previewPlayer === player { self.stopPreview() } }
			},
			notificationCenter.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: player.currentItem, queue: .main) { [weak self, weak player] _ in
				Task { @MainActor [weak self, weak player] in self?.failPreview(ifActive: player) }
			}
		]
		previewStatusObservation = player.currentItem?.observe(\.status, options: [.initial, .new]) { [weak self, weak player] current, _ in
			if current.status == .failed { Task { @MainActor [weak self, weak player] in self?.failPreview(ifActive: player) } }
		}
		player.play()
	}

	func stopPreview() {
		previewObservers.forEach { notificationCenter.removeObserver($0) }; previewObservers.removeAll()
		if let previewTimeObserver { previewPlayer?.removeTimeObserver(previewTimeObserver) }
		previewTimeObserver = nil; previewStatusObservation?.invalidate(); previewStatusObservation = nil
		previewPlayer?.pause(); previewPlayer = nil; previewingURL = nil; previewProgress = 0
	}

	private func failPreview(ifActive player: AVPlayer?) {
		guard let player, previewPlayer === player else { return }
		log(.materialPreviewFailed, level: .error, error: player.currentItem?.error); stopPreview()
	}
	private func fileURL(for item: MaterialItem) -> URL {
		FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
			.appendingPathComponent("素材下载", isDirectory: true).appendingPathComponent("\(item.sanitizedFileName).\(item.fileExtension)")
	}
	private func log(_ event: DiagnosticEvent, level: DiagnosticLevel = .info, url: URL? = nil, status: Int? = nil, start: TimeInterval? = nil, count: Int? = nil, error: Error? = nil) {
		DiagnosticLogger.shared.record(event, level: level, metadata: .init(url: url, statusCode: status, duration: start.map { ProcessInfo.processInfo.systemUptime - $0 }, error: error, count: count))
	}
}

private class DownloadProgressDelegate: NSObject, URLSessionDownloadDelegate {
	let handler: (Double) -> Void
	init(handler: @escaping (Double) -> Void) { self.handler = handler }
	func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
	func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) { if totalBytesExpectedToWrite > 0 { handler(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)) } }
}
