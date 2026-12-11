import SwiftUI
import SwiftData
import Combine
import SDWebImageSwiftUI

enum FavoriteSort: String, CaseIterable {
	case newest, oldest, titleAscending, titleDescending, releaseNewest, releaseOldest
	var title: LocalizedStringKey {
		switch self {
		case .newest: "最近收藏"; case .oldest: "最早收藏"; case .titleAscending: "歌名 A → Z"
		case .titleDescending: "歌名 Z → A"; case .releaseNewest: "发行日期从新到旧"; case .releaseOldest: "发行日期从旧到新"
		}
	}
	func sorted(_ favorites: [FavoriteMusicEntity]) -> [FavoriteMusicEntity] {
		switch self {
		case .newest: return favorites.sorted { $0.createdAt > $1.createdAt }
		case .oldest: return favorites.sorted { $0.createdAt < $1.createdAt }
		case .titleAscending: return favorites.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
		case .titleDescending: return favorites.sorted { $0.title.localizedStandardCompare($1.title) == .orderedDescending }
		case .releaseNewest, .releaseOldest:
			let items = favorites.map(\.musicItem), byID = Dictionary(uniqueKeysWithValues: zip(items.map(\.id), favorites))
			return (self == .releaseNewest ? MusicItemSortTool.sortByYearAndDateNewestFirst(items) : MusicItemSortTool.sortByYearAndDateOldestFirst(items)).compactMap { byID[$0.id] }
		}
	}
}
struct FavoritePins {
	private var dates: [String: Date]
	init(data: Data) { dates = (try? JSONDecoder().decode([String: Date].self, from: data)) ?? [:] }
	func contains(_ item: FavoriteMusicEntity) -> Bool { dates[item.musicKey] == item.createdAt }
	mutating func setPinned(_ value: Bool, for items: [FavoriteMusicEntity]) { for i in items { dates[i.musicKey] = value ? i.createdAt : nil } }
	mutating func retain(_ items: [FavoriteMusicEntity]) { dates = Dictionary(uniqueKeysWithValues: items.filter(contains).map { ($0.musicKey, $0.createdAt) }) }
	var data: Data { let e = JSONEncoder(); e.outputFormatting = .sortedKeys; return (try? e.encode(dates)) ?? Data() }
}
enum FavoriteLibraryActions {
	static func remove(_ keys: Set<String>, from favorites: [FavoriteMusicEntity], in context: ModelContext) throws { try context.transaction { for f in favorites where keys.contains(f.musicKey) { context.delete(f) } } }
}

struct LikedMusicView: View {
	@Environment(\.modelContext) private var modelContext; @Environment(\.dynamicTypeSize) private var typeSize
	@Query(sort: \FavoriteMusicEntity.createdAt, order: .reverse) private var favorites: [FavoriteMusicEntity]
	let viewModel: HomeViewModel
	@State private var blockFilter: MusicBlockFilter
	@AppStorage("mgaide.favorites.sort") private var sort: FavoriteSort = .newest; @AppStorage("mgaide.favorites.grid") private var grid = false; @AppStorage("mgaide.favorites.pins") private var pinData = Data()
	@State private var selecting = false; @State private var selected = Set<String>(); @State private var removal = Set<String>()
	@State private var downloading = false; @State private var actionMessage: LocalizedStringKey?; @State private var query = ""
	init(viewModel: HomeViewModel) { self.viewModel = viewModel; _blockFilter = State(initialValue: viewModel.blockFilter) }

	var body: some View {
		let pins = FavoritePins(data: pinData)
		let shown = sort.sorted(favorites.filter { !blockFilter.excludes(title: $0.title, artist: $0.artist, tag: $0.tag) && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.artist.localizedCaseInsensitiveContains(query)) })
		let pinned = shown.filter(pins.contains), rest = shown.filter { !pins.contains($0) }, queue = (pinned + rest).map(\.musicItem), selectedItems = shown.filter { selected.contains($0.musicKey) }
		List {
			if shown.isEmpty { emptyState.listRowBackground(Color.clear) }
			else {
				Section { Button { if let first = queue.first(where: { $0.playbackURL != nil }) { viewModel.playMusic(first, in: queue) } } label: { Label("播放全部", systemImage: "play.fill").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 4) }.disabled(!queue.contains { $0.playbackURL != nil }) }
				songs(pinned, title: "置顶", queue: queue, pinned: true); songs(rest, title: "歌曲", queue: queue, pinned: false)
			}
		}.listStyle(.insetGrouped).navigationTitle("我喜欢的音乐").navigationBarTitleDisplayMode(.inline).toolbar(.visible, for: .navigationBar).searchable(text: $query, prompt: "搜索收藏的歌曲或歌手")
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				if selecting { Button("完成") { finishSelection() } } else {
					Menu {
						Button("选择歌曲", systemImage: "checkmark.circle") { selecting = true }.disabled(shown.isEmpty)
						Picker("排序", selection: $sort) { ForEach(FavoriteSort.allCases, id: \.self) { Text($0.title).tag($0) } }
						Picker("布局", selection: $grid) { Label("列表", systemImage: "list.bullet").tag(false); Label("网格", systemImage: "square.grid.2x2").tag(true) }
					} label: { Label("整理收藏", systemImage: "ellipsis.circle") }
				}
			}
		}
		.safeAreaInset(edge: .bottom) {
			if selecting {
				HStack {
					Button(selectedItems.count == shown.count && !shown.isEmpty ? "取消全选" : "全选") { selected = selectedItems.count == shown.count ? [] : Set(shown.map(\.musicKey)) }; Spacer()
					Menu {
						let unpin = selectedItems.allSatisfy(pins.contains)
						Button(unpin ? "取消置顶" : "置顶", systemImage: unpin ? "pin.slash" : "pin") { updatePins(!unpin, items: selectedItems); finishSelection() }
						Button("下载歌曲", systemImage: "arrow.down.to.line") { download(selectedItems) }
						Button("取消收藏", systemImage: "heart.slash", role: .destructive) { removal = Set(selectedItems.map(\.musicKey)) }
					} label: { if downloading { ProgressView() } else { Text("操作（\(selectedItems.count)）") } }.disabled(selectedItems.isEmpty || downloading)
				}.padding().background(.bar)
			}
		}
		.onReceive(viewModel.$blockFilter.removeDuplicates()) { blockFilter = $0 }
		.onChange(of: favorites.map(\.musicKey), initial: true) { _, keys in selected.formIntersection(keys); var c = FavoritePins(data: pinData); c.retain(favorites); if pinData != c.data { pinData = c.data } }
		.confirmationDialog("取消收藏？", isPresented: Binding(get: { !removal.isEmpty }, set: { if !$0 { removal = [] } }), titleVisibility: .visible) {
			Button("移除 \(removal.count) 首", role: .destructive) { do { try FavoriteLibraryActions.remove(removal, from: favorites, in: modelContext); finishSelection() } catch { actionMessage = LocalizedStringKey(error.localizedDescription) } }
		}
		.alert("我喜欢的音乐", isPresented: Binding(get: { actionMessage != nil }, set: { if !$0 { actionMessage = nil } })) { Button("好") {} } message: { if let actionMessage { Text(actionMessage) } }
	}
	@ViewBuilder private var emptyState: some View {
		if !query.isEmpty { ContentUnavailableView.search(text: query) }
		else { ContentUnavailableView(favorites.isEmpty ? "还没有喜欢的音乐" : "收藏歌曲已被屏蔽", systemImage: "heart", description: Text(favorites.isEmpty ? "在播放页点亮爱心后，歌曲会保存到这里。" : "可在设置 → 音频中调整屏蔽规则，收藏仍然保留。")) }
	}
	@ViewBuilder private func songs(_ items: [FavoriteMusicEntity], title: LocalizedStringKey, queue: [MusicItem], pinned: Bool) -> some View {
		if !items.isEmpty {
			Section {
				if grid { LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 220 : 126), spacing: 12)], spacing: 14) { ForEach(items, id: \.musicKey) { row($0, queue: queue, pinned: pinned) } }.padding(.vertical, 8) }
				else { ForEach(items, id: \.musicKey) { row($0, queue: queue, pinned: pinned) } }
			} header: { HStack { Text(title); Spacer(); Text(items.count, format: .number) } }
		}
	}
	private func row(_ song: FavoriteMusicEntity, queue: [MusicItem], pinned: Bool) -> some View {
		Button {
			if selecting { if !selected.insert(song.musicKey).inserted { selected.remove(song.musicKey) } } else { viewModel.playMusic(song.musicItem, in: queue) }
		} label: {
			(grid ? AnyLayout(VStackLayout(alignment: .leading, spacing: 7)) : AnyLayout(HStackLayout(spacing: 12))) {
				Color(uiColor: .tertiarySystemFill).aspectRatio(1, contentMode: .fit).overlay { Image(systemName: "music.note").foregroundStyle(.secondary); if !song.cover.isEmpty { WebImage(url: URL(string: song.cover)).resizable().scaledToFill() } }
					.frame(width: grid ? nil : 48, height: grid ? nil : 48).clipShape(RoundedRectangle(cornerRadius: 8))
					.overlay(alignment: .topTrailing) { if selecting { Image(systemName: selected.contains(song.musicKey) ? "checkmark.circle.fill" : "circle").symbolRenderingMode(.palette).foregroundStyle(.white, .tint).background(.black.opacity(0.35), in: Circle()).padding(3) } }.accessibilityHidden(true)
				VStack(alignment: .leading, spacing: 3) { Text(song.title).font(.body.weight(.medium)).foregroundStyle(.primary); if !song.artist.isEmpty { Text(song.artist).font(.caption).foregroundStyle(.secondary) } }.lineLimit(2)
			}.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
		}.buttonStyle(.plain).accessibilityAddTraits(selected.contains(song.musicKey) ? .isSelected : [])
		.contextMenu {
			Button(pinned ? "取消置顶" : "置顶", systemImage: pinned ? "pin.slash" : "pin") { updatePins(!pinned, items: [song]) }
			Button("下载歌曲", systemImage: "arrow.down.to.line") { download([song]) }.disabled(downloading)
			Button("取消收藏", systemImage: "heart.slash", role: .destructive) { removal = [song.musicKey] }
		}
	}
	private func finishSelection() { selected.removeAll(); selecting = false }
	private func updatePins(_ value: Bool, items: [FavoriteMusicEntity]) { var p = FavoritePins(data: pinData); p.setPinned(value, for: items); pinData = p.data }
	private func download(_ favorites: [FavoriteMusicEntity]) {
		guard !downloading else { return }; let items = favorites.map(\.musicItem); downloading = true
		Task {
			var failures = 0; for song in items { do { _ = try await MusicDownloadService.downloadSongFile(for: song) } catch { failures += 1 } }
			actionMessage = failures == 0 ? "已下载 \(items.count) 首" : "已下载 \(items.count - failures) 首，失败 \(failures) 首"; downloading = false
		}
	}
}
