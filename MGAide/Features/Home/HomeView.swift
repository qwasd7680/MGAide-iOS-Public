import SwiftUI
import SDWebImageSwiftUI

struct HomeView: View {
	@ObservedObject var viewModel: HomeViewModel
	let likedMusicTransition, albumTransition: Namespace.ID; let onSelectAlbum: (AlbumData) -> Void; let onFavorites: () -> Void
	@AppStorage("audio.home.order") private var savedOrder = ""; @AppStorage("audio.home.hidden") private var hidden = ""
	@State private var editingHome = false; @State private var showHistory = false
	@Environment(\.horizontalSizeClass) private var widthClass

	var body: some View {
		let order = AudioHomeSection.ordered(savedOrder), hiddenSet = Set(hidden.split(separator: ",").map(String.init)), visible = order.filter { !hiddenSet.contains($0.rawValue) }
		let pairs = widthClass == .regular && !viewModel.albums.isEmpty && visible.drop(while: { $0 != .library }).dropFirst().first == .albums
		ScrollView {
			LazyVStack(alignment: .leading, spacing: 26) {
				ForEach(visible, id: \.self) { section in
					if section == .library && pairs { HStack(alignment: .top, spacing: 24) { librarySection; albumSection } }
					else if section != .albums || !pairs { content(for: section) }
				}
				if viewModel.error != nil, !visible.isEmpty {
					Label { VStack(alignment: .leading, spacing: 6) { Text("部分内容加载失败").font(.subheadline.weight(.semibold)); Button("重新尝试", action: viewModel.retryLoading).disabled(viewModel.isLoading) } } icon: { Image(systemName: "wifi.exclamationmark").foregroundStyle(.secondary) }.padding(.horizontal, 4)
				}
			}.padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 28).readableContent(maxWidth: 1050)
		}.overlay { if visible.isEmpty { ContentUnavailableView { Label("选择首页板块", systemImage: "rectangle.3.group") } actions: { Button("自定义首页") { editingHome = true } } } }
		.background(Color(uiColor: .systemGroupedBackground)).navigationTitle("音频")
		.toolbar { ToolbarItem(placement: .topBarTrailing) { Button("自定义首页", systemImage: "slider.horizontal.3") { editingHome = true } } }
		.task { viewModel.loadMissingLists(); viewModel.loadAlbums() }.sheet(isPresented: $showHistory) { ListeningHistoryView() }
		.sheet(isPresented: $editingHome) {
			NavigationStack {
				List {
					ForEach(order, id: \.self) { s in
						Toggle(isOn: Binding(get: { !hiddenSet.contains(s.rawValue) }, set: { on in var ex = hiddenSet; if on { ex.remove(s.rawValue) } else { ex.insert(s.rawValue) }; hidden = ex.sorted().joined(separator: ",") })) { Label(s.title, systemImage: s.icon) }
					}.onMove { var items = order; items.move(fromOffsets: $0, toOffset: $1); savedOrder = items.map(\.rawValue).joined(separator: ",") }
				}.environment(\.editMode, .constant(.active)).navigationTitle("自定义首页").navigationBarTitleDisplayMode(.inline).toolbar { Button("完成") { editingHome = false } }
			}.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
		}
	}
	@ViewBuilder private func content(for section: AudioHomeSection) -> some View {
		switch section {
		case .lyrics: if !viewModel.musicList.isEmpty { LyricSpotlight(items: viewModel.musicList, libraryRevision: viewModel.libraryRevision) { viewModel.playMusic($0, in: viewModel.musicList, startingAt: $1) } }
		case .recent: RecentMusicSection(music: viewModel.musicList, live: viewModel.liveList, slices: viewModel.sliceList, libraryRevision: viewModel.libraryRevision, isLoading: viewModel.isLoading, onPlay: play)
		case .library: librarySection
		case .albums: albumSection
		case .random: if !viewModel.musicList.isEmpty { RandomPicks(items: viewModel.musicList, libraryRevision: viewModel.libraryRevision, onPlay: play) }
		case .personal:
			VStack(spacing: 0) {
				Button(action: onFavorites) { Label("我喜欢的音乐", systemImage: "heart.fill").foregroundStyle(.pink).homeDisclosureRow() }.modifier(FavoriteSource(namespace: likedMusicTransition))
				Divider().padding(.leading, 52)
				Button { showHistory = true } label: { ListeningSummary() }
			}.buttonStyle(.plain).background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
		}
	}
	private var librarySection: some View {
		VStack(alignment: .leading, spacing: 12) {
			Text("音乐库").font(.title2.bold()).accessibilityAddTraits(.isHeader)
			LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 10)], spacing: 10) {
				ForEach(AudioCategory.allCases, id: \.self) { cat in
					NavigationLink {
						if cat == .materials { MaterialView().navigationTitle(cat.title) }
						else { MusicListView(viewModel: viewModel, initialTab: cat.rawValue, onSelectMusic: play).navigationTitle("曲库").navigationBarTitleDisplayMode(.inline) }
					} label: { Label(cat.title, systemImage: cat.icon).font(.headline).foregroundStyle(cat.color).frame(maxWidth: .infinity, minHeight: 56, alignment: .leading).padding(.horizontal, 14).background(cat.color.opacity(0.11), in: RoundedRectangle(cornerRadius: 15)) }.buttonStyle(.plain)
				}
			}
		}
	}
	@ViewBuilder private var albumSection: some View {
		if !viewModel.albums.isEmpty { AlbumSpeedListenSection(albums: Array(viewModel.albums.prefix(2)), transition: albumTransition, onSelect: onSelectAlbum, horizontalInset: 0) }
		else if viewModel.isLoadingAlbums { ProgressView("正在加载专辑…").font(.subheadline) }
		else if viewModel.albumError != nil { Button("专辑速听加载失败 · 重试", action: viewModel.loadAlbums) }
	}
	private func play(_ item: MusicItem, _ queue: [MusicItem]) { viewModel.playMusic(item, in: queue) }
}
enum AudioHomeSection: String, CaseIterable {
	case lyrics, recent, library, albums, random, personal
	static func ordered(_ saved: String) -> [Self] { var seen = Set<Self>(); return (saved.split(separator: ",").compactMap { Self(rawValue: String($0)) } + allCases).filter { seen.insert($0).inserted } }
	var title: LocalizedStringKey { switch self { case .lyrics: "歌词选段"; case .recent: "近期上新"; case .library: "音乐库"; case .albums: "专辑速听"; case .random: "随机推荐"; case .personal: "收藏与听歌记录" } }
	var icon: String { switch self { case .lyrics: "quote.opening"; case .recent: "sparkles"; case .library: "music.note.house"; case .albums: "square.stack"; case .random: "shuffle"; case .personal: "heart" } }
}
private enum AudioCategory: Int, CaseIterable {
	case music, live, slice, materials
	var title: LocalizedStringKey { switch self { case .music: "常规曲库"; case .live: "线下 Live"; case .slice: "直播切片"; case .materials: "语音素材" } }
	var icon: String { switch self { case .music: "music.note.list"; case .live: "mic.fill"; case .slice: "waveform"; case .materials: "hifispeaker.fill" } }
	var color: Color { switch self { case .music: .pink; case .live: .purple; case .slice: .blue; case .materials: .teal } }
}
private struct FavoriteSource: ViewModifier {
	let namespace: Namespace.ID
	func body(content: Content) -> some View { if #available(iOS 18, *) { content.matchedTransitionSource(id: "likedMusicCard", in: namespace) } else { content } }
}
private extension View { func homeDisclosureRow() -> some View { HStack { self; Spacer(); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }.padding().contentShape(Rectangle()) } }
private struct ListeningSummary: View {
	@ObservedObject private var service = ListeningTimeService.shared; @Environment(\.locale) private var locale
	var body: some View { Label { VStack(alignment: .leading, spacing: 4) { Text("听歌记录"); Text("今日 \(service.formattedToday()) · 本月 \(service.formattedThisMonth()) · 总计 \(service.formattedTotal(locale: locale))").font(.caption).foregroundStyle(.secondary) } } icon: { Image(systemName: "chart.bar.fill").foregroundStyle(.indigo) }.homeDisclosureRow() }
}
struct MusicItemView: View {
	let album: MusicItem; let onTap: () -> Void
	var body: some View {
		Button(action: onTap) {
			HStack(spacing: 12) {
				TrackArtwork(cover: album.cover).frame(width: 54, height: 54)
				VStack(alignment: .leading, spacing: 4) { Text(album.title).font(.headline).lineLimit(2); Text(album.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
				Spacer(minLength: 0)
			}.padding(10).contentShape(Rectangle())
		}.buttonStyle(.plain)
	}
}
