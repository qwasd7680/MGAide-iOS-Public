import SwiftUI
import SwiftData

struct HomeSearchView: View {
	@ObservedObject var viewModel: HomeViewModel; let albumTransition: Namespace.ID; let onSelectAlbum: (AlbumData) -> Void
	@Query(sort: \FavoriteMusicEntity.createdAt, order: .reverse) private var favorites: [FavoriteMusicEntity]
	@ObservedObject private var materials = MaterialService.shared
	@AppStorage("mgaide.searchHistory") private var historyData = Data(); @AppStorage("audio.search.hiddenScopes") private var hiddenScopes = ""
	@AppStorage(AppLanguage.preferenceKey) private var language: AppLanguage = .system
	@State private var cachedHistory: [String] = []; @State private var cachedHidden: Set<String> = []; @State private var showScopes = false; @State private var showClearHistory = false

	private var query: String { viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) }
	private func matches(_ value: String) -> Bool { value.localizedStandardContains(query) }
	private func includes(_ scope: SearchScope) -> Bool { !cachedHidden.contains(scope.rawValue) }
	private func updateHistory(_ entries: [String]) { cachedHistory = entries; if let data = try? JSONEncoder().encode(entries) { historyData = data } }
	private func recordSearch() {
		guard !query.isEmpty else { return }
		updateHistory(Array(([query] + cachedHistory.filter { $0.compare(query, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame }).prefix(12)))
	}

	var body: some View {
		VStack(spacing: 0) {
			if query.isEmpty {
				if cachedHistory.isEmpty { ContentUnavailableView("搜索音乐与工具", systemImage: "magnifyingglass", description: Text("输入歌名、歌手或想打开的功能。")) }
				else { historyView }
			} else { resultsView }
		}.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(Color(uiColor: .systemGroupedBackground)).navigationTitle("搜索")
		.searchable(text: $viewModel.searchQuery, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索音乐与工具").onSubmit(of: .search, recordSearch)
		.toolbar { Button("搜索范围", systemImage: "slider.horizontal.3") { showScopes = true } }.sheet(isPresented: $showScopes) { searchPreferences }
		.onChange(of: viewModel.searchQuery) { _, _ in viewModel.search() }
		.onChange(of: historyData, initial: true) { _, data in cachedHistory = (try? JSONDecoder().decode([String].self, from: data)) ?? [] }
		.onChange(of: hiddenScopes, initial: true) { _, raw in cachedHidden = Set(raw.split(separator: ",").map(String.init)) }
		.task { viewModel.loadMissingLists(); viewModel.loadAlbums(); await materials.load() }.onDisappear { materials.stopPreview() }
		.confirmationDialog("清除搜索记录？", isPresented: $showClearHistory, titleVisibility: .visible) { Button("清除搜索记录", role: .destructive) { updateHistory([]) } }
	}
	private var searchPreferences: some View {
		NavigationStack {
			Form {
				ForEach(SearchScope.allCases, id: \.self) { scope in
					Toggle(scope.title, isOn: Binding(get: { includes(scope) }, set: { on in var next = cachedHidden; if on { next.remove(scope.rawValue) } else { next.insert(scope.rawValue) }; cachedHidden = next; hiddenScopes = next.sorted().joined(separator: ",") }))
				}
			}.navigationTitle("搜索范围").navigationBarTitleDisplayMode(.inline).toolbar { Button("完成") { showScopes = false } }
		}.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
	}
	private var historyView: some View {
		List {
			Section {
				ForEach(cachedHistory, id: \.self) { term in
					Button { viewModel.searchQuery = term; recordSearch() } label: { Label(term, systemImage: "clock.arrow.circlepath").foregroundStyle(.primary) }
						.swipeActions { Button("删除", role: .destructive) { updateHistory(cachedHistory.filter { $0 != term }) } }
				}
			} header: { HStack { Text("搜索记录"); Spacer(); Button("清除搜索记录") { showClearHistory = true } }.textCase(nil) }
		}.listStyle(.insetGrouped).scrollDismissesKeyboard(.interactively)
	}
	@ViewBuilder private var resultsView: some View {
		let songs = includes(.songs) ? viewModel.searchResults : [], albums = includes(.albums) ? viewModel.albumSearchResults : []
		let favoriteSongs = includes(.favorites) ? favorites.compactMap { f -> MusicItem? in (!viewModel.blockFilter.excludes(title: f.title, artist: f.artist, tag: f.tag) && (matches(f.title) || matches(f.artist) || matches(f.tag ?? ""))) ? f.musicItem : nil } : []
		let materialResults = includes(.materials) ? materials.items.filter { matches($0.title) || matches($0.tips ?? "") } : []
		let tools = includes(.tools) ? ToolDestination.allCases.filter { $0.matches(query: query, language: language) } : []
		let settings = includes(.settings) ? SearchShortcut.allCases.filter { matches(language.text($0.rawValue)) || matches($0.rawValue) || $0.aliases.contains(where: matches) } : []
		if songs.isEmpty && albums.isEmpty && favoriteSongs.isEmpty && materialResults.isEmpty && tools.isEmpty && settings.isEmpty {
			if (includes(.songs) && viewModel.isLoading) || (includes(.albums) && viewModel.isLoadingAlbums) || (includes(.materials) && materials.isLoading) { ProgressView("正在加载…").frame(maxHeight: .infinity) }
			else if (includes(.songs) && viewModel.error != nil) || (includes(.albums) && viewModel.albumError != nil) || (includes(.materials) && materials.loadFailed) {
				ContentUnavailableView { Label("部分内容加载失败", systemImage: "wifi.exclamationmark") } actions: { Button("重试") { viewModel.retryLoading(); Task { await materials.load() } } }
			} else { ContentUnavailableView("无搜索结果", systemImage: "magnifyingglass") }
		} else {
			ScrollView {
				LazyVStack(alignment: .leading, spacing: 16) {
					songSection("歌曲", songs: songs)
					if !albums.isEmpty { AlbumSpeedListenSection(albums: albums, transition: albumTransition, onSelect: { recordSearch(); onSelectAlbum($0) }, title: "专辑", horizontalInset: 0) }
					songSection("收藏", songs: favoriteSongs)
					if !tools.isEmpty { Text("工具").font(.headline).accessibilityAddTraits(.isHeader); ForEach(tools) { t in shortcutRow(t.rawValue, icon: t.systemImage, bg: Color("DeafultTheme")) { t.destination.toolbar(.visible, for: .navigationBar) } } }
					if !settings.isEmpty { Text("我的与设置").font(.headline).accessibilityAddTraits(.isHeader); ForEach(settings, id: \.self) { s in shortcutRow(s.rawValue, icon: s.icon, bg: Color(uiColor: .secondarySystemGroupedBackground)) { s.destination } } }
					if !materialResults.isEmpty {
						Text("素材").font(.headline).accessibilityAddTraits(.isHeader)
						ForEach(materialResults) { item in
							MaterialItemCard(item: item, isDownloading: materials.downloadProgress[item.index] != nil, downloadProgress: materials.downloadProgress[item.index] ?? 0, isDownloaded: materials.isDownloaded(item), isPreviewing: materials.previewingURL == item.url, previewProgress: materials.previewingURL == item.url ? materials.previewProgress : 0, onDownload: { recordSearch(); Task { await materials.download(item) } }, onTogglePreview: { recordSearch(); materials.togglePreview(item) })
						}
					}
				}.padding(16).readableContent(maxWidth: 1000)
			}.scrollDismissesKeyboard(.interactively)
		}
	}
	private func shortcutRow<D: View>(_ title: String, icon: String, bg: Color, @ViewBuilder dest: () -> D) -> some View {
		NavigationLink { dest().onAppear { recordSearch() } } label: { Label(LocalizedStringKey(title), systemImage: icon).frame(maxWidth: .infinity, alignment: .leading).padding(14).background(bg, in: RoundedRectangle(cornerRadius: 16)) }.buttonStyle(.plain)
	}
	@ViewBuilder private func songSection(_ title: LocalizedStringKey, songs: [MusicItem]) -> some View {
		if !songs.isEmpty {
			Text(title).font(.headline).accessibilityAddTraits(.isHeader)
			ForEach(songs, id: \.playbackKey) { song in MusicItemView(album: song) { recordSearch(); viewModel.playMusic(song, in: songs) }.background(Color("DeafultTheme"), in: RoundedRectangle(cornerRadius: 25)) }
		}
	}
}
private enum SearchScope: String, CaseIterable {
	case songs, albums, favorites, materials, tools, settings
	var title: LocalizedStringKey { switch self { case .songs: "歌曲"; case .albums: "专辑"; case .favorites: "收藏"; case .materials: "素材"; case .tools: "工具"; case .settings: "我的与设置" } }
}
private enum SearchShortcut: String, CaseIterable {
	case account = "账号设置", exchange = "名片交换", history = "交换记录", offline = "离线音乐", settings = "设置"
	var icon: String { switch self { case .account: "person.crop.circle"; case .exchange: "person.2"; case .history: "clock"; case .offline: "arrow.down.circle"; case .settings: "gearshape" } }
	var aliases: [String] {
		switch self {
		case .account: ["账户", "登录", "account", "login"]; case .exchange: ["蓝牙", "card", "exchange"]; case .history: ["名片", "history"]
		case .offline: ["缓存", "下载", "cache", "offline", "download"]; case .settings: ["偏好", "settings", "preferences"]
		}
	}
	@ViewBuilder var destination: some View {
		switch self {
		case .account: SettingsAccountView(); case .exchange: CardChangeView(); case .history: ExchangeHistoryView()
		case .offline: SettingsSongCacheView(); case .settings: SettingView()
		}
	}
}
