import SwiftUI
import SwiftData
import Combine

struct SettingsSongCacheView: View {
	private static let cacheDidChangePublisher = NotificationCenter.default.publisher(for: SongPlaybackCache.didChange).debounce(for: .milliseconds(150), scheduler: RunLoop.main)
	@EnvironmentObject private var player: HomeViewModel; @Environment(\.modelContext) private var modelContext
	@Query private var favorites: [FavoriteMusicEntity]
	@AppStorage(SongPlaybackCache.automaticCachingKey) private var automaticCaching = true
	@State private var downloaded = false; @State private var entries: [SongPlaybackCache.Entry] = []; @State private var totalBytes: Int64 = 0
	@State private var favoriteKeys: Set<String> = []; @State private var editing = false; @State private var selection: Set<URL> = []
	@State private var loading = true; @State private var pendingRemoval: [SongPlaybackCache.Entry] = []; @State private var message: String?
	@State private var saving = false; @State private var revision = 0

	var body: some View {
		List {
			Section { Picker("离线音乐", selection: $downloaded) { Text("播放缓存").tag(false); Text("已下载").tag(true) }.pickerStyle(.segmented).disabled(saving) }.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
			if !downloaded { Section { Toggle("通过无线局域网缓存歌曲", isOn: $automaticCaching) } footer: { Text("播放时保存音频供离线收听。系统可在空间不足时清理播放缓存。") } }
			Section {
				if loading { HStack { Spacer(); ProgressView(); Spacer() } }
				else if entries.isEmpty { ContentUnavailableView(downloaded ? "还没有下载歌曲" : "还没有播放缓存", systemImage: downloaded ? "arrow.down.circle" : "waveform", description: Text(downloaded ? "在播放器中选择「下载歌曲」。" : "开启缓存后，在无线局域网下播放歌曲即可保存。")).listRowBackground(Color.clear) }
				else { ForEach(entries) { row($0) } }
			} header: { if !loading, !entries.isEmpty { Text("\(entries.count) 首 · \(totalBytes.formatted(.byteCount(style: .file)))") } }
		}.listStyle(.insetGrouped).navigationTitle("离线音乐").navigationBarTitleDisplayMode(.inline).toolbar(.visible, for: .navigationBar)
		.toolbar { if !entries.isEmpty { ToolbarItem(placement: .topBarTrailing) { Button(editing ? "完成" : "选择") { editing.toggle(); selection.removeAll() } } } }
		.safeAreaInset(edge: .bottom) {
			if editing {
				HStack {
					Button(selection.count == entries.count ? "取消全选" : "全选") { selection = selection.count == entries.count ? [] : Set(entries.map(\.id)) }; Spacer()
					if !downloaded {
						Menu {
							Button("保存到已下载", systemImage: "arrow.down.to.line") { saveDownloads(selectedEntries) }
							Button("添加到我喜欢的音乐", systemImage: "heart") { favorite(selectedEntries) }
						} label: { if saving { ProgressView() } else { Label("更多", systemImage: "ellipsis.circle") } }.disabled(selection.isEmpty || saving); Spacer()
					}
					Button("删除", role: .destructive) { pendingRemoval = selectedEntries }.disabled(selection.isEmpty || saving)
				}.padding().background(.bar)
			}
		}
		.onChange(of: downloaded) { _, _ in selection.removeAll(); editing = false; entries = []; totalBytes = 0; loading = true; revision += 1 }
		.onChange(of: favorites, initial: true) { _, items in favoriteKeys = Set(items.map(\.musicKey)) }
		.onReceive(Self.cacheDidChangePublisher) { _ in revision += 1 }
		.task(id: revision) { await reload() }.refreshable { await reload() }
		.confirmationDialog(downloaded ? "删除下载的歌曲？" : "删除播放缓存？", isPresented: Binding(get: { !pendingRemoval.isEmpty }, set: { if !$0 { pendingRemoval = [] } }), titleVisibility: .visible) {
			Button("删除 \(pendingRemoval.count) 首", role: .destructive) {
				let removed = pendingRemoval, fromDownloads = downloaded
				Task { do { try await SongPlaybackCache.shared.remove(removed, downloaded: fromDownloads) } catch { message = error.localizedDescription } }
			}
		}
		.alert("离线音乐", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("好") {} } message: { Text(message ?? "") }
	}
	private var selectedEntries: [SongPlaybackCache.Entry] { entries.filter { selection.contains($0.id) } }
	private func row(_ entry: SongPlaybackCache.Entry) -> some View {
		Button {
			if editing { if !selection.insert(entry.id).inserted { selection.remove(entry.id) } } else { player.playMusic(entry.item, in: entries.map(\.item)) }
		} label: {
			HStack(spacing: 12) {
				Image(systemName: editing ? (selection.contains(entry.id) ? "checkmark.circle.fill" : "circle") : "play.circle.fill").font(.title2).foregroundStyle(.tint)
				VStack(alignment: .leading, spacing: 4) {
					Text(entry.item.title).font(.body).lineLimit(2)
					Text([entry.item.artist, entry.bytes.formatted(.byteCount(style: .file))].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
				}
			}.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
		}.buttonStyle(.plain).accessibilityAddTraits(selection.contains(entry.id) ? .isSelected : []).disabled(!editing && entry.item.isBlocked(by: player.blockFilter))
		.swipeActions { Button("删除", systemImage: "trash", role: .destructive) { pendingRemoval = [entry] } }
		.contextMenu {
			if !downloaded {
				Button("保存到已下载", systemImage: "arrow.down.to.line") { saveDownloads([entry]) }
				if !favoriteKeys.contains(entry.item.favoriteKey) { Button("添加到我喜欢的音乐", systemImage: "heart") { favorite([entry]) } }
			}
			ShareLink(item: entry.file)
			Button("删除", systemImage: "trash", role: .destructive) { pendingRemoval = [entry] }
		}
	}
	private func saveDownloads(_ selected: [SongPlaybackCache.Entry]) {
		guard !saving, !selected.isEmpty else { return }; saving = true
		Task { defer { saving = false }; let (saved, failed) = await SongPlaybackCache.shared.keepDownloads(selected); if failed > 0 { message = "已保存 \(saved) 首，失败 \(failed) 首" } else if saved > 0 { downloaded = true } }
	}
	private func favorite(_ selected: [SongPlaybackCache.Entry]) {
		for entry in selected where favoriteKeys.insert(entry.item.favoriteKey).inserted { modelContext.insert(FavoriteMusicEntity(item: entry.item)) }; selection.removeAll(); editing = false
	}
	private func reload() async {
		let scope = downloaded
		do {
			let result = try await SongPlaybackCache.shared.entries(downloaded: scope); guard !Task.isCancelled, scope == downloaded else { return }
			entries = result; totalBytes = result.reduce(0) { $0 + $1.bytes }; selection.formIntersection(result.map(\.id)); if result.isEmpty { editing = false }
		} catch { guard !Task.isCancelled, scope == downloaded else { return }; message = error.localizedDescription }
		loading = false
	}
}
