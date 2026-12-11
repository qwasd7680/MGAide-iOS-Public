import SwiftUI
import SwiftData
import SDWebImageSwiftUI
import SafariServices

struct AlbumSpeedListenSection: View {
	let albums: [AlbumData]
	let transition: Namespace.ID
	let onSelect: (AlbumData) -> Void
	var title = "专辑速听"
	var horizontalInset: CGFloat = 16
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			Text(LocalizedStringKey(title)).font(.title2.bold()).accessibilityAddTraits(.isHeader)
			LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
				ForEach(albums) { album in
					Button { onSelect(album) } label: {
						VStack(alignment: .leading, spacing: 8) {
							let image = WebImage(url: URL(string: album.cover)) { $0.resizable().scaledToFill() } placeholder: { Color(.secondarySystemFill).overlay { Image(systemName: "opticaldisc") } }.aspectRatio(1, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 20))
							if #available(iOS 18.0, *), !reduceMotion { image.matchedTransitionSource(id: album.id, in: transition) } else { image }
							Text(album.title).font(.headline).foregroundStyle(.primary).lineLimit(1)
						}
					}.buttonStyle(.plain).accessibilityLabel("\(album.title)，查看专辑")
				}
			}
		}.padding(.horizontal, horizontalInset)
	}
}

struct AlbumDetailView: View {
	let initialAlbum: AlbumData
	@ObservedObject var viewModel: HomeViewModel
	@Environment(\.modelContext) private var modelContext
	@Query private var favorites: [FavoriteMusicEntity]
	@State private var selectedTab = 0
	@State private var imageCollection: AlbumImageCollection?
	@State private var selectedVideo: AlbumVideo?
	@State private var sharedFile: AlbumSharedFile?
	@State private var transferTask: Task<Void, Never>?
	@State private var resultMessage: String?
	private var album: AlbumData { viewModel.albumDetails(for: initialAlbum) }
	private var songs: [MusicItem] { album.visibleSongs(using: viewModel.blockFilter) }

	var body: some View {
		ScrollView {
			LazyVStack(alignment: .leading, spacing: 20) {
				HStack(alignment: .center, spacing: 20) {
					coverImage(album.cover, size: 120, radius: 20)
					VStack(alignment: .leading, spacing: 10) {
						if !album.releaseDate.isEmpty { Text("发布于 \(album.releaseDate)").font(.caption).foregroundStyle(.secondary) }
						if !album.description.isEmpty { Text(album.description).font(.subheadline).foregroundStyle(.secondary) }
						Text("\(songs.count) 首歌曲").font(.caption).foregroundStyle(.secondary)
						Button { viewModel.playAlbum(album) } label: { Label("播放全部", systemImage: "play.fill") }.buttonStyle(.borderedProminent).disabled(!songs.contains { $0.playbackURL != nil })
					}
					Spacer(minLength: 0)
				}
				Picker("专辑内容", selection: $selectedTab) { Text("歌曲列表").tag(0); Text("关联内容").tag(1) }.pickerStyle(.segmented)
				if selectedTab == 0 { songList } else { relatedContent }
			}.padding(20).readableContent(maxWidth: 900)
		}
		.themedPageBackground().navigationTitle(album.title).navigationBarTitleDisplayMode(.inline).toolbar(.visible, for: .navigationBar)
		.fullScreenCover(item: $imageCollection) { AlbumImageViewer(collection: $0) }
		.sheet(item: $selectedVideo) { AlbumVideoPage(url: $0.url).ignoresSafeArea() }
		.sheet(item: $sharedFile) { AppShareSheet(items: [$0.url]) }
		.alert("专辑速听", isPresented: Binding(get: { resultMessage != nil }, set: { if !$0 { resultMessage = nil } })) { Button("好", role: .cancel) {} } message: { Text(resultMessage ?? "") }
		.onDisappear { transferTask?.cancel() }
	}
	@ViewBuilder
	private var songList: some View {
		if songs.isEmpty {
			ContentUnavailableView("暂无可播放歌曲", systemImage: "music.note.list", description: Text(album.songs.isEmpty ? "这张专辑暂未提供歌曲。" : "专辑歌曲已被屏蔽，可在音频设置中调整。"))
		} else {
			LazyVStack(spacing: 0) {
				ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
					HStack(spacing: 8) {
						Button { viewModel.playAlbum(album, startingAt: song) } label: {
							HStack(spacing: 12) {
								coverImage(album.cover, size: 48, radius: 10)
								VStack(alignment: .leading, spacing: 4) {
									Text(song.title).font(.body.weight(.medium)).foregroundStyle(.primary).lineLimit(1)
									Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
								}
								Spacer(minLength: 0)
								if viewModel.currentSong?.playbackKey == song.playbackKey, viewModel.isPlaying { Image(systemName: "speaker.wave.2.fill").font(.caption).accessibilityLabel("正在播放") }
							}.contentShape(Rectangle())
						}.buttonStyle(.plain).disabled(song.playbackURL == nil)
						Menu { songActions(song) } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }.accessibilityLabel("\(song.title)，更多操作")
					}.padding(12).contextMenu { songActions(song) }
					if index < songs.count - 1 { Divider().padding(.leading, 72) }
				}
			}.background(Color("DeafultTheme")).clipShape(RoundedRectangle(cornerRadius: 20))
		}
	}
	@ViewBuilder
	private func songActions(_ song: MusicItem) -> some View {
		let liked = favorites.contains { $0.musicKey == song.favoriteKey }
		Button { viewModel.toggleFavorite(song, in: modelContext) } label: { Label(liked ? "取消收藏" : "收藏", systemImage: liked ? "heart.slash" : "heart") }
		Button { exportSong(song, sharing: false) } label: { Label("下载歌曲", systemImage: "arrow.down.to.line") }.disabled(transferTask != nil || song.playbackURL == nil)
		Button { exportSong(song, sharing: true) } label: { Label("分享歌曲", systemImage: "square.and.arrow.up") }.disabled(transferTask != nil || song.playbackURL == nil)
		if let url = URL(string: song.bvLink), ["http", "https"].contains(url.scheme?.lowercased() ?? "") { Link(destination: url) { Label("打开 B 站视频", systemImage: "play.tv") } }
	}
	@ViewBuilder
	private var relatedContent: some View {
		let cards: [(String, String, AlbumImageCollection)] = (album.lyricBookImages.first.map { [(album.lyricBookTitle, $0.url, AlbumImageCollection(title: album.lyricBookTitle, images: album.lyricBookImages, initialIndex: 0))] } ?? [])
			+ album.pictures.enumerated().map { ($1.title.isEmpty ? "特典 \($0 + 1)" : $1.title, $1.url, AlbumImageCollection(title: "专辑特典", images: album.pictures, initialIndex: $0)) }
		if !cards.isEmpty {
			Text("专辑特典").font(.title3.bold())
			ScrollView(.horizontal) {
				LazyHStack(alignment: .top, spacing: 16) {
					ForEach(Array(cards.enumerated()), id: \.offset) { _, card in
						Button { imageCollection = card.2 } label: {
							VStack(alignment: .leading, spacing: 8) { coverImage(card.1, size: 140, radius: 16); Text(card.0).font(.subheadline).foregroundStyle(.primary).lineLimit(2) }.frame(width: 140, alignment: .leading)
						}.buttonStyle(.plain)
					}
				}
			}.scrollIndicators(.hidden)
		}
		if !album.videos.isEmpty {
			Text("专辑视频").font(.title3.bold())
			ForEach(album.videos) { video in
				Button { if viewModel.isPlaying { viewModel.togglePlayPause() }; selectedVideo = video } label: { Label(video.title, systemImage: "play.rectangle.fill").frame(maxWidth: .infinity, alignment: .leading).padding() }.buttonStyle(.bordered)
			}
		}
		if !album.staff.isEmpty { Text("制作名单").font(.title3.bold()); Text(album.staff).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled) }
		if cards.isEmpty && album.videos.isEmpty && album.staff.isEmpty { ContentUnavailableView("暂无关联内容", systemImage: "photo.on.rectangle") }
	}
	private func coverImage(_ url: String, size: CGFloat, radius: CGFloat) -> some View {
		WebImage(url: URL(string: url)).resizable().scaledToFill().frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: radius))
	}
	private func exportSong(_ song: MusicItem, sharing: Bool) {
		guard transferTask == nil else { return }
		transferTask = Task {
			defer { transferTask = nil }
			do {
				let url: URL
				if let existing = MusicDownloadService.existingDownloadedFileURL(for: song) {
					url = existing
				} else {
					url = try await MusicDownloadService.downloadSongFile(for: song)
				}
				try Task.checkCancellation()
				if sharing { sharedFile = AlbumSharedFile(url: url) } else { resultMessage = "已下载「\(song.title)」" }
			} catch { if !Task.isCancelled { resultMessage = "操作失败：\(error.localizedDescription)" } }
		}
	}
}

private struct AlbumVideoPage: UIViewControllerRepresentable {
	let url: URL
	func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
	func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
struct AlbumSharedFile: Identifiable { let id = UUID(); let url: URL }
