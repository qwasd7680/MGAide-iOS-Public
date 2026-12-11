import Foundation
import Combine

enum PlaybackMode: String {
	case shuffle, repeatOne, repeatAll
	var iconName: String { self == .shuffle ? "shuffle" : (self == .repeatOne ? "repeat.1" : "repeat") }
	var title: String { self == .shuffle ? "随机播放" : (self == .repeatOne ? "单曲循环" : "列表循环") }
	var next: PlaybackMode { self == .shuffle ? .repeatOne : (self == .repeatOne ? .repeatAll : .shuffle) }
	static func load(forKey key: String) -> PlaybackMode {
		UserDefaults.standard.string(forKey: key).flatMap(PlaybackMode.init(rawValue:)) ?? .repeatAll
	}
	func save(forKey key: String) { UserDefaults.standard.set(rawValue, forKey: key) }
	func nextIndex(from current: Int?, count: Int, step: Int) -> Int? {
		guard count > 0 else { return nil }
		switch self {
		case .shuffle: return count == 1 ? 0 : (0..<count).filter { $0 != current }.randomElement()
		case .repeatOne: return current ?? 0
		case .repeatAll:
			let next = (current ?? (step > 0 ? -1 : 0)) + step
			return next < 0 ? count - 1 : (next >= count ? 0 : next)
		}
	}
}

@MainActor
final class AudioHomeViewModel: ObservableObject {
	@Published private(set) var musicItems: [MusicItem] = []
	@Published private(set) var currentItem: MusicItem?
	@Published private(set) var isPlaying = false
	@Published private(set) var currentTime: Double = 0
	@Published private(set) var duration: Double = 0
	@Published var isPlayerExpanded = false
	@Published private(set) var lyrics: [LRCLine] = []
	@Published private(set) var currentLyricIndex: Int = -1
	@Published private(set) var playbackMode: PlaybackMode
	var playbackModeIconName: String { playbackMode.iconName }
	var playbackModeTitle: String { playbackMode.title }

	private weak var audioPlayer: AudioPlayerServiceProtocol?
	private var currentIndex: Int?, lyricsTask: Task<Void, Never>?, audioObserverID: UUID?
	private var unfilteredMusicItems: [MusicItem] = [], blockFilter = MusicBlockFilter()
	private var blockSubscription: AnyCancellable?
	private let modeKey = "audio.playback.mode"

	init(blockSettings: AudioBlockSettings? = nil) {
		playbackMode = .load(forKey: modeKey)
		blockSubscription = (blockSettings ?? AppSettings.audioBlocking).$filter.sink { [weak self] in
			self?.blockFilter = $0; self?.applyBlockFilter()
		}
	}
	deinit { if let audioObserverID, let audioPlayer { audioPlayer.removeObserver(audioObserverID) } }

	private func applyBlockFilter() {
		musicItems = unfilteredMusicItems.excludingBlocked(by: blockFilter)
		currentIndex = musicItems.firstIndex { $0.id == currentItem?.id }
	}
	func moveItem(from source: IndexSet, to destination: Int) {
		let current = currentIndex.flatMap { musicItems.indices.contains($0) ? musicItems[$0] : nil }
		musicItems.move(fromOffsets: source, toOffset: destination)
		unfilteredMusicItems = unfilteredMusicItems.mergingVisibleOrder(musicItems)
		if let current { currentIndex = musicItems.firstIndex { $0.id == current.id } }
	}
	func bindAudioPlayer(_ player: AudioPlayerServiceProtocol) {
		if let audioObserverID { player.removeObserver(audioObserverID) }
		audioPlayer = player
		audioObserverID = player.addObserver(
			onStateChange: { [weak self] playing in Task { @MainActor [weak self] in self?.isPlaying = playing } },
			onProgress: { [weak self] current, total in
				Task { @MainActor [weak self] in self?.currentTime = current; self?.duration = total; self?.updateCurrentLyricIndex(currentTime: current) }
			},
			onItemDidFinish: { [weak self] in Task { @MainActor [weak self] in if self?.currentItem != nil { self?.playNext() } } }
		)
	}
	func load(using apiClient: APIClientProtocol) async {
		do { unfilteredMusicItems = try await apiClient.fetchMusicList(); applyBlockFilter() }
		catch { unfilteredMusicItems = []; musicItems = [] }
	}
	func play(item: MusicItem) { if let i = musicItems.firstIndex(where: { $0.id == item.id }) { playAt(index: i) } }
	func togglePlayPause() {
		guard audioPlayer != nil else { return }
		if isPlaying { audioPlayer?.pause() }
		else if let currentItem, currentItem.isBlocked(by: blockFilter) { playNext() }
		else { audioPlayer?.resume() }
	}
	func playNext() { if let i = playbackMode.nextIndex(from: currentIndex, count: musicItems.count, step: 1) { playAt(index: i) } }
	func playPrevious() { if let i = playbackMode.nextIndex(from: currentIndex, count: musicItems.count, step: -1) { playAt(index: i) } }
	func togglePlaybackMode() { setPlaybackMode(playbackMode.next) }
	func setPlaybackMode(_ mode: PlaybackMode) { playbackMode = mode; mode.save(forKey: modeKey) }
	func formatTime(_ seconds: Double) -> String { ListeningTimeService.formatMMSS(seconds) }
	func seek(to seconds: Double) {
		guard seconds.isFinite else { return }
		let safe = min(max(0, seconds), duration)
		audioPlayer?.seek(to: safe); currentTime = safe
	}
	private func playAt(index: Int) {
		guard musicItems.indices.contains(index), let url = musicItems[index].playbackURL else { return }
		let item = musicItems[index]
		currentIndex = index; currentItem = item; currentTime = 0; duration = 0; currentLyricIndex = -1; lyrics = []
		audioPlayer?.updateNowPlaying(title: item.title, artist: item.artist, duration: 0, artworkURL: URL(string: item.cover))
		audioPlayer?.play(item: item, sourceURL: url)
		loadLyrics(from: item.lyrics)
	}
	private func loadLyrics(from urlString: String) {
		lyricsTask?.cancel()
		lyricsTask = Task {
			do { let loaded = try await LyricsService.shared.fetchLyrics(from: urlString); guard !Task.isCancelled else { return }; lyrics = loaded; updateCurrentLyricIndex(currentTime: currentTime) }
			catch { if !Task.isCancelled { lyrics = [] } }
		}
	}
	private func updateCurrentLyricIndex(currentTime: Double) {
		currentLyricIndex = LyricsService.shared.findCurrentLyricIndex(for: currentTime, in: lyrics)
	}
}
