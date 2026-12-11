import SwiftUI
import WidgetKit

struct MainTabView: View {
	private enum AudioDestination: Hashable { case favorites }
	private static let primaryTabs: [(tab: AppTab, title: LocalizedStringKey, icon: String)] = [
		(.audio, "音频", "music.note"), (.tools, "工具", "wrench.and.screwdriver"), (.dynamic, "动态", "newspaper"), (.mine, "我的", "person")
	]

	@State private var selectedTab: AppTab = .audio
	@EnvironmentObject private var appModel: AppModel
	@EnvironmentObject private var viewModel: HomeViewModel
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@AppStorage(MusicWidgetSnapshot.visibilityKey) private var showPlaybackOnWidgets = true
	@AppStorage(ContentEndpoints.preferenceKey) private var contentAddress = ""
	@Namespace private var likedMusicTransition
	@Namespace private var albumTransition
	@Namespace private var searchAlbumTransition
	@State private var showMusicDetail = false
	@State private var showLogin = false
	@State private var showCardChange = false
	@State private var audioPath = NavigationPath()
	@State private var searchPath = NavigationPath()
	@State private var widgetUpdateTask: Task<Void, Never>?
	@Binding var musicWidgetRoute: MusicWidgetRoute?

	var body: some View {
		tabs
			.onChange(of: selectedTab) { oldTab, newTab in viewModel.isSearching = newTab == .search; if oldTab == .search { viewModel.clearSearch() } }
			.onChange(of: musicWidgetRoute, initial: true) { _, route in
				guard let route else { return }
				audioPath = NavigationPath(); searchPath = NavigationPath()
				showMusicDetail = route == .player && viewModel.currentSong != nil
				if route == .favorites { audioPath.append(AudioDestination.favorites) }
				selectedTab = route == .search ? .search : .audio; musicWidgetRoute = nil
			}
			.onChange(of: viewModel.currentSong?.playbackKey) { _, key in if key == nil { showMusicDetail = false }; scheduleWidgetUpdate() }
			.onChange(of: showPlaybackOnWidgets) { _, _ in scheduleWidgetUpdate() }
			.onChange(of: contentAddress) { _, _ in viewModel.reloadContent() }
			.onChange(of: viewModel.isPlaying) { _, _ in scheduleWidgetUpdate() }
			.onChange(of: viewModel.lyrics.first?.id) { _, _ in scheduleWidgetUpdate() }
			.onChange(of: viewModel.duration > 0) { _, _ in scheduleWidgetUpdate() }
			.onDisappear { widgetUpdateTask?.cancel() }
			.fullScreenCover(isPresented: $showMusicDetail) {
				if let song = viewModel.currentSong {
					FullScreenPlayerView(song: song, isPlaying: viewModel.isPlaying, currentTime: viewModel.currentTime, duration: viewModel.duration,
						lyrics: viewModel.lyrics, currentLyricIndex: viewModel.currentLyricIndex, onPlayPause: viewModel.togglePlayPause,
						onNext: viewModel.playNext, onPrevious: viewModel.playPrevious, onSeek: seek, playbackModeIconName: viewModel.playbackModeIconName,
						onTogglePlaybackMode: viewModel.togglePlaybackMode, onClose: { showMusicDetail = false }, playlist: viewModel.playlist,
						onSelectPlaylistItem: { viewModel.playMusic($0, in: viewModel.playlist) },
						onMovePlaylistItem: viewModel.movePlaylistItems(from:to:), onSelectPlaybackMode: viewModel.setPlaybackMode)
				} else { Color.clear.onAppear { showMusicDetail = false } }
			}
			.background(Color.clear)
	}

	@ViewBuilder private var tabs: some View {
		if #available(iOS 26.1, *) { modernTabs.tabViewBottomAccessory(isEnabled: viewModel.currentSong != nil) { miniPlayer } }
		else if #available(iOS 26.0, *) { modernTabs.tabViewBottomAccessory { miniPlayer } }
		else {
			TabView(selection: $selectedTab) {
				ForEach(Self.primaryTabs, id: \.tab) { legacyTab($0.tab, title: $0.title, icon: $0.icon) }
				legacyTab(.search, title: "搜索", icon: "magnifyingglass")
			}
		}
	}

	@available(iOS 26.0, *)
	private var modernTabs: some View {
		TabView(selection: $selectedTab) {
			ForEach(Self.primaryTabs, id: \.tab) { item in Tab(item.title, systemImage: item.icon, value: item.tab) { tabContent(item.tab) } }
			Tab(value: AppTab.search, role: .search) { tabContent(.search) }
		}.tabBarMinimizeBehavior(.onScrollDown)
	}

	private func legacyTab(_ tab: AppTab, title: LocalizedStringKey, icon: String) -> some View {
		tabContent(tab)
			.safeAreaInset(edge: .bottom, spacing: 0) { if viewModel.currentSong != nil { miniPlayer.background(.ultraThinMaterial) } }
			.tabItem { Label(title, systemImage: icon) }.tag(tab)
	}

	@ViewBuilder private func tabContent(_ tab: AppTab) -> some View {
		switch tab {
		case .audio:
			NavigationStack(path: $audioPath) {
				HomeView(viewModel: viewModel, likedMusicTransition: likedMusicTransition, albumTransition: albumTransition,
					onSelectAlbum: { audioPath.append($0) }, onFavorites: { audioPath.append(AudioDestination.favorites) })
					.navigationDestination(for: AlbumData.self) { zoomed(AlbumDetailView(initialAlbum: $0, viewModel: viewModel), id: $0.id, in: albumTransition) }
					.navigationDestination(for: AudioDestination.self) { _ in zoomed(LikedMusicView(viewModel: viewModel), id: "likedMusicCard", in: likedMusicTransition) }
			}
		case .tools: ToolsView().id(contentAddress)
		case .dynamic: NavigationStack { HanserDynamicView(service: appModel.dynamicService) }
		case .mine:
			NavigationStack {
				MineView(isLogin: $showLogin, showCardChange: $showCardChange)
					.navigationDestination(isPresented: $showLogin) { LoginView() }
					.navigationDestination(isPresented: $showCardChange) { CardChangeView() }
			}
		case .search:
			NavigationStack(path: $searchPath) {
				HomeSearchView(viewModel: viewModel, albumTransition: searchAlbumTransition, onSelectAlbum: { searchPath.append($0) })
					.navigationDestination(for: AlbumData.self) { zoomed(AlbumDetailView(initialAlbum: $0, viewModel: viewModel), id: $0.id, in: searchAlbumTransition) }
			}
		}
	}

	@ViewBuilder private func zoomed<V: View, ID: Hashable>(_ view: V, id: ID, in ns: Namespace.ID) -> some View {
		if #available(iOS 18, *), !reduceMotion { view.navigationTransition(.zoom(sourceID: id, in: ns)) } else { view }
	}

	private func seek(_ position: Double) { viewModel.seek(to: position); scheduleWidgetUpdate() }

	private func scheduleWidgetUpdate() {
		widgetUpdateTask?.cancel()
		widgetUpdateTask = Task { @MainActor in
			try? await Task.sleep(for: .milliseconds(600))
			guard !Task.isCancelled else { return }
			let snapshot = showPlaybackOnWidgets ? viewModel.currentSong.map { song in
				MusicWidgetSnapshot(title: song.title, artist: song.artist, capturedAt: .now, position: viewModel.currentTime,
					duration: viewModel.duration, isPlaying: viewModel.isPlaying,
					lyrics: viewModel.lyrics.map { .init(position: $0.timeInSeconds, text: $0.text) })
			} : nil
			MusicWidgetSnapshot.save(snapshot)
			WidgetCenter.shared.reloadTimelines(ofKind: MusicWidgetKind.player.rawValue)
			WidgetCenter.shared.reloadTimelines(ofKind: MusicWidgetKind.lyrics.rawValue)
		}
	}

	@ViewBuilder private var miniPlayer: some View {
		if let song = viewModel.currentSong {
			MiniPlayerView(song: song, isPlaying: viewModel.isPlaying, currentTime: viewModel.currentTime, duration: viewModel.duration,
				onPlayPause: viewModel.togglePlayPause, onNext: viewModel.playNext, onPrevious: viewModel.playPrevious,
				onSeek: seek, onExpand: { showMusicDetail = true }).padding(.horizontal, 12).padding(.vertical, 8)
		}
	}
}
