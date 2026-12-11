import SwiftUI

struct SettingsBlockedArtistsView: View {
	@EnvironmentObject private var appModel: AppModel
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@ObservedObject private var settings = AppSettings.audioBlocking
	@State private var artistGroups: [ArtistGroup] = []
	@State private var isLoading = false
	@State private var loadError: String?
	@State private var hanserGroup: ArtistGroup?

	var body: some View {
		let pool = Dictionary(uniqueKeysWithValues: artistGroups.map { ($0.id, $0) })
		let blocked = ArtistGroup.groups(from: settings.filter.blockedArtists).map { pool[$0.id] ?? $0 }
		let blockedKeys = Set(settings.filter.blockedArtists.map(ArtistGroup.key(for:)))
		let unblocked = artistGroups.filter { !blockedKeys.contains($0.id) }
		List {
			Section("已屏蔽") {
				if blocked.isEmpty { Text("暂未屏蔽任何歌手").foregroundStyle(.secondary) }
				ForEach(blocked) { artistRow($0, blocked: true) }
			}
			Section("未屏蔽") {
				if isLoading { ProgressView("正在加载歌手…") }
				if let loadError {
					VStack(alignment: .leading, spacing: 8) { Text(loadError).font(.caption).foregroundStyle(.secondary); Button("重试") { Task { await loadArtists() } }.disabled(isLoading) }
				}
				ForEach(unblocked) { artistRow($0, blocked: false) }
				if !isLoading && loadError == nil && unblocked.isEmpty { Text("暂无未屏蔽歌手").foregroundStyle(.secondary) }
			}
		}
		.themedPageBackground().navigationTitle("屏蔽歌手").navigationBarTitleDisplayMode(.inline)
		.task { if artistGroups.isEmpty { await loadArtists() } }
		.sheet(item: $hanserGroup) { group in
			ScrollView {
				VStack(spacing: 20) {
					Text("屏蔽失败").font(.title2.bold())
					Image("HanserBlockMeme").resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 16)).accessibilityLabel("我脸给你给多了是吧")
					Button { settings.unblock(group); hanserGroup = nil } label: { Text("取消屏蔽").frame(maxWidth: .infinity) }
						.buttonStyle(.borderedProminent).controlSize(.large)
				}
				.frame(maxWidth: 400).padding(24).frame(maxWidth: .infinity)
			}
			.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
		}
	}

	private func artistRow(_ group: ArtistGroup, blocked: Bool) -> some View {
		Button {
			if group.triggersHanserEasterEgg { hanserGroup = group; return }
			withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
				if blocked { settings.unblock(group) } else { settings.block(group) }
			}
		} label: {
			HStack { Text(group.displayName).foregroundStyle(.primary); Spacer(); Image(systemName: blocked ? "minus.circle" : "nosign").foregroundStyle(.secondary) }
				.contentShape(Rectangle())
		}
		.buttonStyle(.plain).accessibilityHint(blocked ? "取消屏蔽此歌手" : "屏蔽此歌手的歌曲")
	}

	private func loadArtists() async {
		guard !isLoading else { return }
		isLoading = true; defer { isLoading = false }
		async let m: [MusicItem]? = try? appModel.apiClient.fetchMusicList()
		async let l: [MusicItem]? = try? appModel.apiClient.fetchLiveList()
		async let s: [MusicItem]? = try? appModel.apiClient.fetchSliceList()
		let lists = await [m, l, s]
		guard !Task.isCancelled else { return }
		artistGroups = ArtistGroup.groups(from: lists.compactMap { $0 }.flatMap { $0 }.flatMap { ArtistGroup.names(in: $0.artist) })
		loadError = lists.contains(where: { $0 == nil }) ? "部分曲库加载失败，歌手列表可能不完整。" : nil
	}
}
