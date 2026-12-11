import SwiftUI
import SwiftData
import Combine

@MainActor
class HomeViewModel: ObservableObject {
	enum LibraryList: CaseIterable { case music, live, slice }

	@Published private(set) var musicList: [MusicItem] = [] { didSet { libraryRevision &+= 1; if isSearching { search() } } }
	@Published private(set) var liveList: [MusicItem] = [] { didSet { libraryRevision &+= 1; if isSearching { search() } } }
	@Published private(set) var sliceList: [MusicItem] = [] { didSet { libraryRevision &+= 1; if isSearching { search() } } }
	@Published private(set) var albums: [AlbumData] = [] { didSet { libraryRevision &+= 1 } }
	@Published private(set) var libraryRevision: Int = 0
	@Published private(set) var isLoadingAlbums = false
	@Published private(set) var albumError: String?
	@Published var currentSong: MusicItem?
	@Published var isPlaying = false
	@Published var currentTime: Double = 0
	@Published var duration: Double = 0
	@Published var isLoading = false
	@Published var error: String?
	@Published private(set) var lyrics: [LRCLine] = []
	@Published private(set) var currentLyricIndex: Int = -1
	@Published private(set) var playbackMode: PlaybackMode
	@Published var isSearching = false
	@Published var searchQuery = ""
	@Published private(set) var searchResults: [MusicItem] = []
	@Published private(set) var albumSearchResults: [AlbumData] = []
	@Published private(set) var playlist: [MusicItem] = []
	@Published private(set) var blockFilter = MusicBlockFilter()
	var playbackModeIconName: String { playbackMode.iconName }
	var playbackModeTitle: String { playbackMode.title }

	private var playbackQueue: [MusicItem] = []
	private let apiClient: APIClientProtocol
	private var loadingLists: Set<LibraryList> = []
	private var contentGeneration = 0
	private var listErrors: [LibraryList: String] = [:]
	private var unfilteredLists: [LibraryList: [MusicItem]] = [:]
	private var blockSubscription: AnyCancellable?
	private var unfilteredAlbums: [AlbumData]?
	private let audioService: AudioPlayerServiceProtocol
	private let listeningTime = ListeningTimeService.shared
	private var pendingPlaybackRecord: (token: UInt64, item: MusicItem)?
	private var playbackToken: UInt64 = 0
	private var lyricsTask: Task<Void, Never>?
	private var audioObserverID: UUID?
	private var lastProgressPublishTime: Double = 0
	private var lastPublishedCurrentTime: Double = 0
	private let modeKey = "home.playback.mode"

	init(apiClient: APIClientProtocol = APIClient.shared, blockSettings: AudioBlockSettings? = nil,
		 audioService: AudioPlayerServiceProtocol? = nil) {
		self.apiClient = apiClient
		self.audioService = audioService ?? AVAudioPlayerService.shared
		playbackMode = .load(forKey: modeKey)
		bindAudioCallbacks()
		blockSubscription = (blockSettings ?? AppSettings.audioBlocking).$filter.sink { [weak self] in
			self?.applyBlockFilter($0)
		}
	}
	deinit { if let audioObserverID { audioService.removeObserver(audioObserverID) } }

	func bindAudioCallbacks() {
		if let audioObserverID { audioService.removeObserver(audioObserverID) }
		audioObserverID = audioService.addObserver(
			onStateChange: { [weak self] playing in
				Task { @MainActor [weak self] in
					guard let self else { return }
					self.isPlaying = playing
					if playing {
						if let pending = self.pendingPlaybackRecord, pending.token == self.playbackToken {
							self.pendingPlaybackRecord = nil
							self.listeningTime.recordPlayback(pending.item)
						}
						self.listeningTime.startTracking()
					} else {
						self.listeningTime.stopTracking()
					}
				}
			},
			onProgress: { [weak self] current, total in
				Task { @MainActor [weak self] in
					guard let self else { return }
					let now = ProcessInfo.processInfo.systemUptime
					guard now - self.lastProgressPublishTime >= 0.25
						|| abs(current - self.lastPublishedCurrentTime) >= 0.25
						|| self.duration != total else { return }
					self.currentTime = current
					if self.duration != total { self.duration = total }
					self.lastProgressPublishTime = now
					self.lastPublishedCurrentTime = current
					self.updateCurrentLyricIndex(currentTime: current)
				}
			},
			onItemDidFinish: { [weak self] in
				Task { @MainActor [weak self] in self?.handleCurrentSongDidFinish() }
			}
		)
	}

	func loadLiveList() { loadList(.live) }
	func loadSliceList() { loadList(.slice) }
	func loadMusicList() { loadList(.music) }
	func loadMissingLists() { for list in LibraryList.allCases where unfilteredLists[list] == nil { loadList(list) } }
	func albumDetails(for album: AlbumData) -> AlbumData { unfilteredAlbums?.first { $0.id == album.id } ?? album }
	func retryLoading() {
		if albumError != nil { loadAlbums() }
		for list in LibraryList.allCases where listErrors[list] != nil { loadList(list) }
	}

	func reloadContent() {
		contentGeneration &+= 1
		loadingLists.removeAll()
		listErrors.removeAll()
		unfilteredLists.removeAll()
		unfilteredAlbums = nil
		isLoadingAlbums = false
		for list in LibraryList.allCases { refreshList(list) }
		refreshAlbums()
		search()
		if currentSong == nil {
			playbackQueue.removeAll()
			refreshPlaylist()
		}
		loadMissingLists()
		loadAlbums()
	}

	func loadAlbums() {
		guard unfilteredAlbums == nil, !isLoadingAlbums else { return }
		isLoadingAlbums = true; albumError = nil
		let generation = contentGeneration
		Task {
			defer { if generation == contentGeneration { isLoadingAlbums = false } }
			do {
				let albums = try await apiClient.fetchAlbums()
				guard generation == contentGeneration else { return }
				unfilteredAlbums = albums
				refreshAlbums(); search()
			} catch { if generation == contentGeneration { albumError = error.localizedDescription } }
		}
	}

	func reorderList(_ list: LibraryList, items: [MusicItem]) {
		unfilteredLists[list] = (unfilteredLists[list] ?? []).mergingVisibleOrder(items)
		refreshList(list)
	}

	func movePlaylistItems(from source: IndexSet, to destination: Int) {
		var reordered = playlist
		reordered.move(fromOffsets: source, toOffset: destination)
		playbackQueue = playbackQueue.mergingVisibleOrder(reordered)
		refreshPlaylist()
	}

	private func loadList(_ list: LibraryList) {
		guard unfilteredLists[list] == nil, !loadingLists.contains(list) else { return }
		loadingLists.insert(list); listErrors[list] = nil; syncLoadingState()
		let generation = contentGeneration
		Task {
			defer { if generation == contentGeneration { loadingLists.remove(list); syncLoadingState() } }
			do {
				let items: [MusicItem] = switch list {
				case .music: try await apiClient.fetchMusicList()
				case .live: try await apiClient.fetchLiveList()
				case .slice: try await apiClient.fetchSliceList()
				}
				guard generation == contentGeneration else { return }
				unfilteredLists[list] = items
				refreshList(list)
				if list == .music, playbackQueue.isEmpty { playbackQueue = items; refreshPlaylist() }
			} catch { if generation == contentGeneration { listErrors[list] = error.localizedDescription } }
		}
	}

	private func syncLoadingState() {
		isLoading = !loadingLists.isEmpty
		error = LibraryList.allCases.compactMap { listErrors[$0] }.first
	}

	private func applyBlockFilter(_ filter: MusicBlockFilter) {
		blockFilter = filter
		for list in LibraryList.allCases where unfilteredLists[list] != nil { refreshList(list) }
		refreshAlbums(); refreshPlaylist()
		if isSearching { search() }
		if let currentSong, currentSong.isBlocked(by: filter) {
			if playlist.isEmpty {
				audioService.stop(); self.currentSong = nil; isPlaying = false
				currentTime = 0; duration = 0; lyrics = []; currentLyricIndex = -1
			} else if isPlaying { playNext() }
		}
	}

	private func refreshList(_ list: LibraryList) {
		let visible = (unfilteredLists[list] ?? []).excludingBlocked(by: blockFilter)
		switch list { case .music: musicList = visible; case .live: liveList = visible; case .slice: sliceList = visible }
	}

	private func refreshAlbums() {
		albums = (unfilteredAlbums ?? []).compactMap { $0.filteringSongs(using: blockFilter) }
	}

	private func refreshPlaylist() {
		let source = playbackQueue.isEmpty ? (unfilteredLists[.music] ?? musicList) : playbackQueue
		playlist = source.excludingBlocked(by: blockFilter)
	}

	func playAlbum(_ album: AlbumData, startingAt song: MusicItem? = nil) {
		let queue = albumDetails(for: album).visibleSongs(using: blockFilter).filter { $0.playbackURL != nil }
		let selected = song.flatMap { req in queue.first { $0.playbackKey == req.playbackKey } } ?? (song == nil ? queue.first : nil)
		if let selected { playMusic(selected, in: queue) }
	}

	func playMusic(_ item: MusicItem, in playlist: [MusicItem]? = nil, startingAt position: Double = 0) {
		guard !item.isBlocked(by: blockFilter), let playURL = item.playbackURL else { return }
		if let playlist, !playlist.isEmpty { playbackQueue = playlist }
		else if playbackQueue.isEmpty { playbackQueue = musicList }
		refreshPlaylist()
		let start = (position.isFinite && position > 0) ? position : 0
		playbackToken &+= 1
		currentSong = item
		currentTime = start
		duration = 0
		currentLyricIndex = -1
		lyrics = []
		lastProgressPublishTime = 0
		lastPublishedCurrentTime = start
		pendingPlaybackRecord = (playbackToken, item)
		audioService.updateNowPlaying(title: item.title, artist: item.artist, duration: 0, artworkURL: URL(string: item.cover))
		audioService.play(item: item, sourceURL: playURL)
		if start > 0 { audioService.seek(to: start) }
		loadLyrics(from: item.lyrics)
	}

	func togglePlayPause() {
		if isPlaying { audioService.pause() }
		else if let currentSong, currentSong.isBlocked(by: blockFilter) { playNext() }
		else { audioService.resume() }
	}

	func playNext() { stepPlayback(by: 1) }
	func playPrevious() { stepPlayback(by: -1) }
	func togglePlaybackMode() { setPlaybackMode(playbackMode.next) }
	func setPlaybackMode(_ mode: PlaybackMode) { playbackMode = mode; mode.save(forKey: modeKey) }

	private func handleCurrentSongDidFinish() {
		guard let currentSong else { return }
		if playbackMode == .repeatOne, !currentSong.isBlocked(by: blockFilter) { playMusic(currentSong); return }
		stepPlayback(by: 1)
	}

	private func stepPlayback(by step: Int) {
		let playable = playlist.filter { $0.playbackURL != nil }
		guard !playable.isEmpty else { return }
		let currentIndex = currentSong.flatMap { song in playable.firstIndex { $0.playbackKey == song.playbackKey } }
		if let next = playbackMode.nextIndex(from: currentIndex, count: playable.count, step: step) {
			playMusic(playable[next])
		}
	}

	func seek(to seconds: Double) {
		guard seconds.isFinite else { return }
		let safe = duration > 0 ? min(max(0, seconds), duration) : max(0, seconds)
		audioService.seek(to: safe)
		currentTime = safe; lastPublishedCurrentTime = safe
		lastProgressPublishTime = ProcessInfo.processInfo.systemUptime
		updateCurrentLyricIndex(currentTime: safe)
	}

	private func loadLyrics(from urlString: String) {
		lyricsTask?.cancel()
		lyricsTask = Task { [weak self] in
			guard let self else { return }
			do {
				let loaded = try await LyricsService.shared.fetchLyrics(from: urlString)
				guard !Task.isCancelled else { return }
				self.lyrics = loaded
				self.updateCurrentLyricIndex(currentTime: self.currentTime)
			} catch {
				print("[Lyrics] Failed to load: \(error.localizedDescription)")
				if !Task.isCancelled { self.lyrics = [] }
			}
		}
	}

	private func updateCurrentLyricIndex(currentTime: Double) {
		let next = LyricsService.shared.findCurrentLyricIndex(for: currentTime, in: lyrics)
		if next != currentLyricIndex { currentLyricIndex = next }
	}

	func search() {
		let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !query.isEmpty else { searchResults = []; albumSearchResults = []; return }
		albumSearchResults = albums.filter { $0.title.localizedStandardContains(query) }
		var seen = Set<String>(), out: [MusicItem] = []
		func scan(_ items: [MusicItem]) {
			for item in items where seen.insert(item.playbackKey).inserted {
				if item.title.localizedStandardContains(query) || item.artist.localizedStandardContains(query)
					|| (item.tag?.localizedStandardContains(query) ?? false) { out.append(item) }
			}
		}
		scan(musicList); scan(liveList); scan(sliceList)
		for album in albums { scan(album.visibleSongs(using: blockFilter)) }
		searchResults = out
	}

	func clearSearch() { searchQuery = ""; searchResults = []; albumSearchResults = []; isSearching = false }

	private func favoriteDescriptor(for item: MusicItem) -> FetchDescriptor<FavoriteMusicEntity> {
		let key = item.favoriteKey
		return FetchDescriptor(predicate: #Predicate { $0.musicKey == key })
	}

	func isFavorite(_ item: MusicItem, in modelContext: ModelContext) -> Bool {
		((try? modelContext.fetchCount(favoriteDescriptor(for: item))) ?? 0) > 0
	}

	func toggleFavorite(_ item: MusicItem, in modelContext: ModelContext) {
		if let existing = try? modelContext.fetch(favoriteDescriptor(for: item)).first { modelContext.delete(existing) }
		else { modelContext.insert(FavoriteMusicEntity(item: item)) }
	}

	func batchFavorite(_ items: [MusicItem], in modelContext: ModelContext) -> (favorited: Int, skipped: Int) {
		var existing = Set(((try? modelContext.fetch(FetchDescriptor<FavoriteMusicEntity>())) ?? []).map(\.musicKey))
		var favorited = 0, skipped = 0
		for item in items {
			if existing.insert(item.favoriteKey).inserted {
				modelContext.insert(FavoriteMusicEntity(item: item)); favorited += 1
			} else { skipped += 1 }
		}
		return (favorited, skipped)
	}

	func batchDownload(_ items: [MusicItem]) async -> (downloaded: Int, failed: Int) {
		var downloaded = 0, failed = 0
		for item in items {
			guard !Task.isCancelled else { break }
			do { _ = try await MusicDownloadService.downloadSongFile(for: item); downloaded += 1 }
			catch { if Task.isCancelled { break }; failed += 1 }
		}
		return (downloaded, failed)
	}
}
