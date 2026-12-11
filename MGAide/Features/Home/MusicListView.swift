import SwiftUI
import SDWebImageSwiftUI
import SwiftData
import AlertKit

enum MusicLibraryLayout: String { case list, grid }

struct MusicListView: View {
	@Environment(\.modelContext) private var modelContext; @ObservedObject var viewModel: HomeViewModel
	@State private var selectedTab: Int; @State private var isEditMode = false; @State private var selectedKeys: Set<UUID> = []
	@State private var showBatchResultAlert = false; @State private var alertMessage = ""
	@AppStorage("mgaide.musicLibraryLayout") private var layout: MusicLibraryLayout = .list
	let onSelectMusic: (MusicItem, [MusicItem]) -> Void; private let tabs: [LocalizedStringKey] = ["常规", "活动", "切片"]
	init(viewModel: HomeViewModel, initialTab: Int = 0, onSelectMusic: @escaping (MusicItem, [MusicItem]) -> Void) { self.viewModel = viewModel; _selectedTab = State(initialValue: initialTab); self.onSelectMusic = onSelectMusic }

	private var currentItemsBinding: Binding<[MusicItem]> {
		switch selectedTab {
		case 0: Binding(get: { viewModel.musicList }, set: { viewModel.reorderList(.music, items: $0) })
		case 1: Binding(get: { viewModel.liveList }, set: { viewModel.reorderList(.live, items: $0) })
		default: Binding(get: { viewModel.sliceList }, set: { viewModel.reorderList(.slice, items: $0) })
		}
	}
	private var currentItems: [MusicItem] { currentItemsBinding.wrappedValue }
	private var coverGroups: [[MusicItem]] {
		let key: (MusicItem) -> String = { $0.cover.isEmpty ? $0.id.uuidString : $0.cover }, groups = Dictionary(grouping: currentItems, by: key); var visited = Set<String>()
		return currentItems.compactMap { let k = key($0); return visited.insert(k).inserted ? groups[k] : nil }
	}
	var body: some View {
		GeometryReader { geo in
			let isWide = geo.size.width > 700, inset: CGFloat = isWide ? 48 : 16, contentWidth = min(geo.size.width, 1200)
			VStack(spacing: 0) {
				MusicListTopBar(tabs: tabs, selectedTabIndex: $selectedTab, items: currentItemsBinding, isEditMode: $isEditMode, layout: $layout, selectedCount: selectedKeys.count, onDownload: batchDownload, onFavorite: batchFavorite)
				ScrollView {
					if layout == .grid { coverGrid(width: contentWidth, horizontalInset: inset) }
					else {
						LazyVGrid(columns: AdaptiveLayout.columns(for: contentWidth), spacing: isWide ? 12 : 10) {
							ForEach(currentItems, id: \.id) { album in
								ZStack {
									Color("DeafultTheme").clipShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
									MusicItemView(album: album) { if isEditMode { if !selectedKeys.insert(album.id).inserted { selectedKeys.remove(album.id) } } else { onSelectMusic(album, currentItems) } }
									if isEditMode {
										HStack { Spacer(); Image(systemName: selectedKeys.contains(album.id) ? "checkmark.circle.fill" : "circle").font(.title2).foregroundColor(selectedKeys.contains(album.id) ? .blue : .gray.opacity(0.5)).padding(.trailing, 16).transition(.scale.combined(with: .opacity)) }
									}
								}.onLongPressGesture(minimumDuration: 0.5) { if !isEditMode { isEditMode = true; selectedKeys.insert(album.id) } }
							}
						}.padding(.horizontal, inset).padding(.vertical, 12)
					}
				}
			}
		}.overlay {
			if currentItems.isEmpty {
				if viewModel.isLoading { ProgressView("正在加载…").allowsHitTesting(false) }
				else if viewModel.error != nil { ContentUnavailableView { Label("曲库加载失败", systemImage: "wifi.exclamationmark") } actions: { Button("重试", action: viewModel.retryLoading) }.fixedSize(horizontal: false, vertical: true) }
				else { ContentUnavailableView("暂无可显示的歌曲", systemImage: "music.note.list").allowsHitTesting(false) }
			}
		}.animation(.easeInOut(duration: 0.2), value: isEditMode).animation(.spring(response: 0.3, dampingFraction: 0.7), value: selectedKeys.count)
		.onChange(of: isEditMode) { _, editing in if !editing { selectedKeys.removeAll() } }
		.onChange(of: selectedTab) { _, _ in selectedKeys.removeAll(); isEditMode = false }
		.onChange(of: viewModel.libraryRevision) { _, _ in selectedKeys.formIntersection(currentItems.map(\.id)) }
		.alert("批量操作结果", isPresented: $showBatchResultAlert) { Button("确定", role: .cancel) {} } message: { Text(alertMessage) }
	}
	private func coverGrid(width: CGFloat, horizontalInset: CGFloat) -> some View {
		LazyVGrid(columns: [GridItem(.adaptive(minimum: width > 700 ? 190 : 135), spacing: 12)], spacing: 12) {
			ForEach(coverGroups, id: \.first?.id) { songs in
				if let song = songs.first {
					let keys = Set(songs.map(\.id)), isSelected = keys.isSubset(of: selectedKeys)
					Button {
						if isEditMode { if isSelected { selectedKeys.subtract(keys) } else { selectedKeys.formUnion(keys) } }
						else if let firstPlayable = songs.first(where: { $0.playbackURL != nil }) { onSelectMusic(firstPlayable, songs) }
					} label: {
						VStack(alignment: .leading, spacing: 6) {
							Color("DeafultTheme").aspectRatio(1, contentMode: .fit).overlay { WebImage(url: URL(string: song.cover)).resizable().scaledToFill().clipped() }.clipShape(RoundedRectangle(cornerRadius: 14))
								.overlay(alignment: .topTrailing) { if isEditMode { Image(systemName: isSelected ? "checkmark.circle.fill" : "circle").font(.title2).padding(6).background(.regularMaterial, in: Circle()).padding(8) } }
							Text(song.title).font(.subheadline.bold()).lineLimit(1); Text("\(songs.count) 首").font(.caption).foregroundStyle(.secondary)
						}
					}.buttonStyle(.plain).simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in isEditMode = true; selectedKeys.formUnion(keys) }).accessibilityAddTraits(isSelected ? .isSelected : [])
				}
			}
		}.padding(.horizontal, horizontalInset).padding(.vertical, 12).readableContent(maxWidth: 1200)
	}
	private func batchDownload() {
		let selected = currentItems.filter { selectedKeys.contains($0.id) }; guard !selected.isEmpty else { return }
		Task {
			let (d, f) = await viewModel.batchDownload(selected)
			await MainActor.run { alertMessage = "已添加 \(d) 个下载任务" + (f > 0 ? "，\(f) 个失败" : ""); showBatchResultAlert = true; isEditMode = false; selectedKeys = [] }
		}
	}
	private func batchFavorite() {
		let selected = currentItems.filter { selectedKeys.contains($0.id) }; guard !selected.isEmpty else { return }
		let (f, s) = viewModel.batchFavorite(selected, in: modelContext)
		alertMessage = "已收藏 \(f) 首歌曲" + (s > 0 ? "，\(s) 首已存在" : ""); showBatchResultAlert = true; isEditMode = false; selectedKeys = []
	}
}

struct MusicListTopBar: View {
	let tabs: [LocalizedStringKey]; @Binding var selectedTabIndex: Int; @Binding var items: [MusicItem]; @Binding var isEditMode: Bool; @Binding var layout: MusicLibraryLayout
	let selectedCount: Int; let onDownload, onFavorite: () -> Void; @Namespace private var glassTabSpace
	var body: some View { AppGlassEffectContainer { if isEditMode { batchActionBar } else { normalBar } }.animation(.easeInOut(duration: 0.25), value: isEditMode).padding(.horizontal, 16).padding(.vertical, 8) }
	private var normalBar: some View {
		HStack(spacing: 8) {
			Menu {
				Button("添加时间 从新到旧") { items = MusicItemSortTool.sortByIndexDescending(items) }; Button("添加时间 从旧到新") { items = MusicItemSortTool.sortByIndexAscending(items) }
				Button("时间 从新到旧") { items = MusicItemSortTool.sortByYearAndDateNewestFirst(items) }; Button("时间 从旧到新") { items = MusicItemSortTool.sortByYearAndDateOldestFirst(items) }
				Button("标题 A->Z") { items = MusicItemSortTool.sortByTitleAZ(items) }; Button("标题 Z->A") { items = MusicItemSortTool.sortByTitleZA(items) }
				Picker("显示方式", selection: $layout) { Label("列表", systemImage: "list.bullet").tag(MusicLibraryLayout.list); Label("封面网格", systemImage: "square.grid.2x2").tag(MusicLibraryLayout.grid) }
			} label: { Image(systemName: "arrow.up.arrow.down").font(.system(size: 14)).frame(maxWidth: 45, maxHeight: 29) }.menuStyle(.button).buttonBorderShape(.capsule).appGlassEffect().foregroundColor(.primary)
			Spacer(); Picker("导航", selection: $selectedTabIndex) { ForEach(0..<tabs.count, id: \.self) { Text(tabs[$0]).tag($0) } }.pickerStyle(.segmented).padding(.horizontal); Spacer()
			Button { isEditMode = true } label: { Image(systemName: "list.bullet") }.appGlassButtonStyle().appGlassEffectID("listButton", in: glassTabSpace)
		}
	}
	private var batchActionBar: some View {
		HStack(spacing: 8) {
			batchCapsuleButton("arrow.down.circle", action: onDownload); Spacer(); Text("已选 \(selectedCount) 首").font(.system(size: 14, weight: .medium)).foregroundColor(.primary)
			batchCapsuleButton("heart", action: onFavorite); Spacer(); Button { isEditMode = false } label: { Image(systemName: "xmark") }.appGlassButtonStyle().appGlassEffectID("closeButton", in: glassTabSpace)
		}
	}
	private func batchCapsuleButton(_ icon: String, action: @escaping () -> Void) -> some View {
		Button(action: action) { Image(systemName: icon).font(.system(size: 14)).frame(maxWidth: 45, maxHeight: 29) }.disabled(selectedCount == 0).buttonBorderShape(.capsule).appGlassEffect().foregroundColor(selectedCount == 0 ? .secondary : .primary)
	}
}
