import SwiftUI
import SDWebImageSwiftUI
import SDWebImage
import UIKit
import AVKit
import CoreImage
import SwiftData
import AlertKit
import UniformTypeIdentifiers

struct MiniPlayerView: View {
	let song: MusicItem; let isPlaying: Bool; let currentTime, duration: Double
	let onPlayPause, onNext, onPrevious: () -> Void; let onSeek: (Double) -> Void; let onExpand: () -> Void

	var body: some View {
		if #available(iOS 26.0, *) { MiniPlayerAccessoryLayout { playerContent(isInline: $0) } }
		else { playerContent(isInline: false) }
	}

	private func playerContent(isInline: Bool) -> some View {
		HStack {
			Button(action: onExpand) {
				HStack(spacing: 10) {
					MiniPlayerCoverView(coverURL: song.cover)
					VStack(alignment: .leading, spacing: 4) {
						Text(song.title).font(.subheadline.weight(.semibold)).foregroundColor(.primary).lineLimit(1).marquee()
						Text(song.artist).font(.caption).foregroundColor(.secondary).lineLimit(1).marquee()
					}.frame(maxWidth: .infinity, alignment: .leading)
				}.contentShape(Rectangle())
			}.buttonStyle(.plain).accessibilityIdentifier("player.expand")
			Spacer()
			HStack(spacing: 0) {
				if !isInline { btn("backward.end.fill", 18, "上一首", onPrevious) }
				btn(isPlaying ? "pause.fill" : "play.fill", 24, isPlaying ? "暂停" : "播放", onPlayPause)
				if !isInline { btn("forward.end.fill", 18, "下一首", onNext) }
			}.buttonStyle(.plain)
			Spacer(minLength: 6)
		}
	}

	private func btn(_ icon: String, _ size: CGFloat, _ label: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
		Button(action: action) {
			Image(systemName: icon).font(.system(size: size, weight: .semibold)).foregroundColor(.primary).frame(width: 44, height: 44).contentShape(Rectangle())
		}.accessibilityLabel(label)
	}
}

@available(iOS 26.0, *)
private struct MiniPlayerAccessoryLayout<Content: View>: View {
	@Environment(\.tabViewBottomAccessoryPlacement) private var placement
	@ViewBuilder let content: (Bool) -> Content
	var body: some View { content(placement == .inline) }
}

private struct MiniPlayerCoverView: View {
	let coverURL: String
	@StateObject private var loader = Loader()
	var body: some View {
		Group {
			if let image = loader.image { Image(uiImage: image).resizable().scaledToFill() }
			else { RoundedRectangle(cornerRadius: 8).fill(.quaternary).overlay { Image(systemName: "music.note").foregroundStyle(.secondary) } }
		}
		.frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityHidden(true)
		.onAppear { loader.load(coverURL) }.onChange(of: coverURL) { _, v in loader.load(v) }
	}
	@MainActor private final class Loader: ObservableObject {
		@Published private(set) var image: UIImage?
		private var currentURL: String?, op: SDWebImageOperation?
		deinit { op?.cancel() }
		func load(_ urlString: String) {
			guard currentURL != urlString else { return }
			currentURL = urlString; op?.cancel(); image = nil
			guard let url = URL(string: urlString) else { return }
			op = SDWebImageManager.shared.loadImage(with: url, options: [.retryFailed, .highPriority], progress: nil) { [weak self] img, _, _, _, _, _ in
				if let self, currentURL == urlString { self.image = img }
			}
		}
	}
}

struct PlayerDownloadStatus {
	struct Identity: Hashable {
		let sourceURL, title, artist: String
		init(_ song: MusicItem) { sourceURL = song.down; title = song.title; artist = song.artist }
	}
	private var tracks: Set<Identity> = []
	func isDownloaded(_ song: MusicItem) -> Bool { tracks.contains(Identity(song)) }
	mutating func setDownloaded(_ value: Bool, for song: MusicItem) {
		if value { tracks.insert(Identity(song)) } else { tracks.remove(Identity(song)) }
	}
}

private enum PlayerContentPanel: Hashable { case artwork, lyrics, queue }
private struct PlayerArtworkAnchorKey: PreferenceKey {
	static var defaultValue: [PlayerContentPanel: Anchor<CGRect>] { [:] }
	static func reduce(value: inout [PlayerContentPanel: Anchor<CGRect>], nextValue: () -> [PlayerContentPanel: Anchor<CGRect>]) {
		value.merge(nextValue(), uniquingKeysWith: { _, new in new })
	}
}

struct FullScreenPlayerView: View {
	let song: MusicItem; let isPlaying: Bool; let currentTime, duration: Double
	let lyrics: [LRCLine]; let currentLyricIndex: Int
	let onPlayPause, onNext, onPrevious: () -> Void; let onSeek: (Double) -> Void
	let playbackModeIconName: String; let onTogglePlaybackMode, onClose: () -> Void
	let playlist: [MusicItem]; let onSelectPlaylistItem: (MusicItem) -> Void
	var onMovePlaylistItem: ((IndexSet, Int) -> Void)? = nil
	var onSelectPlaybackMode: ((PlaybackMode) -> Void)? = nil

	@Environment(\.modelContext) private var modelContext
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
	@Environment(\.dynamicTypeSize) private var dynamicTypeSize
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@AppStorage("mgaide.playerImmersionMode") private var immersionMode: PlayerImmersionMode = .manual
	@AppStorage("mgaide.playerManualLandscapeImmersion") private var manualImmersion = false
	@ScaledMetric(relativeTo: .largeTitle) private var handheldFontSize: CGFloat = 36
	@ScaledMetric(relativeTo: .title) private var lyricDynamicScale: CGFloat = 1
	@ScaledMetric(relativeTo: .title2) private var splitTitleFontSize: CGFloat = 28
	@ScaledMetric(relativeTo: .title3) private var splitArtistFontSize: CGFloat = 22
	@Query(sort: \FavoriteMusicEntity.createdAt, order: .reverse) private var favoriteMusicItems: [FavoriteMusicEntity]

	@State private var showLyrics = false; @State private var didSelectInitialLyricsPanel = false
	@State private var shareFile: PlayerShareFile?; @State private var dragOffset: CGFloat = 0
	@State private var gradientColors = Self.defaultGradient; @State private var displayedCoverURL = ""
	@State private var flowingBackgroundEnabled = AppSettings.flowingBackgroundEnabled
	@State private var flowingColors: [Color] = FlowingBackgroundConfig.defaultPalette
	@State private var showQueue = false; @State private var automaticImmersion = false
	@State private var showHandheldLyrics = false; @State private var showLyricsAppearance = false
	@State private var showComments = false; @GestureState private var isTouchingSplitPlayer = false
	@State private var isScrubbing = false; @State private var scrubTime: Double = 0
	@State private var downloadStatus = PlayerDownloadStatus(); @State private var showTranslation = true
	@State private var areControlsHidden = false; @State private var controlsIdleTask: Task<Void, Never>?
	@State private var measuredPhoneControlsHeight: CGFloat?

	private static let defaultGradient = [Color(red: 0.55, green: 0.30, blue: 0.48), Color(red: 0.22, green: 0.14, blue: 0.20)]
	private var contentPanel: PlayerContentPanel { showQueue ? .queue : (showLyrics && hasLyrics ? .lyrics : .artwork) }
	private var panelAnimation: Animation { reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.52, dampingFraction: 0.88, blendDuration: 0.16) }
	private var panelContentTransition: AnyTransition {
		.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.22).delay(reduceMotion ? 0 : 0.06)),
					removal: .opacity.animation(.easeOut(duration: 0.12)))
	}
	private var hasLyrics: Bool { !lyrics.isEmpty }
	private var hasTranslation: Bool { lyrics.contains { $0.translationText != nil } }
	private var isFavorite: Bool { favoriteMusicItems.contains { $0.musicKey == song.favoriteKey } }
	private var isDownloaded: Bool { downloadStatus.isDownloaded(song) }
	private var displayedTime: Double { isScrubbing ? scrubTime : currentTime }

	var body: some View {
		GeometryReader { geo in
			let size = geo.size, bottomInset = geo.safeAreaInsets.bottom, isWide = AdaptiveLayout.usesSplitPlayer(size)
			ZStack {
				if showHandheldLyrics {
					handheldLyrics(size: size).padding(.top, geo.safeAreaInsets.top).padding(.bottom, bottomInset)
				} else if isWide {
					iPadSplitLayout(size: size, topPadding: geo.safeAreaInsets.top, bottomPadding: bottomInset, allowsImmersion: size.width > size.height)
				} else if size.height < 500 && size.width >= 560 && !dynamicTypeSize.isAccessibilitySize {
					compactLandscapePlayer(size: size, insets: geo.safeAreaInsets)
				} else if size.height < 500 || dynamicTypeSize.isAccessibilitySize {
					let h = max(size.height, dynamicTypeSize.isAccessibilitySize ? 760 : 600), w = min(size.width, 560)
					ScrollView { phoneLayout(size: CGSize(width: w, height: h), topInset: geo.safeAreaInsets.top, bottomInset: bottomInset).frame(width: w, height: h).frame(maxWidth: .infinity) }
				} else {
					phoneLayout(size: CGSize(width: min(size.width, 640), height: size.height), topInset: geo.safeAreaInsets.top, bottomInset: bottomInset).readableContent(maxWidth: 640)
				}
			}
			.ignoresSafeArea(edges: .vertical)
			.background { backgroundLayers(size: size, geometry: geo).allowsHitTesting(false).accessibilityHidden(true) }
			.offset(y: dragOffset > 0 ? dragOffset : 0)
			.simultaneousGesture(dismissGesture(size: size, isWide: isWide), including: isWide || showHandheldLyrics ? .subviews : .all)
			.onChange(of: isWide, initial: true) { _, wide in showInitialLyricsIfNeeded(isWide: wide) }
			.onChange(of: isWide && size.width > size.height) { _, ok in if !ok { automaticImmersion = false } }
			.onChange(of: hasLyrics) { _, _ in showInitialLyricsIfNeeded(isWide: isWide) }
			.onChange(of: PlayerDownloadStatus.Identity(song), initial: true) { _, _ in refreshDownloadStatus() }
			.onReceive(NotificationCenter.default.publisher(for: SongPlaybackCache.didChange).receive(on: RunLoop.main)) { _ in refreshDownloadStatus() }
			.task(id: song.cover) {
				await updateMaskColor(from: song.cover, isDark: colorScheme == .dark)
				guard !Task.isCancelled else { return }
				withAnimation(.easeInOut(duration: 0.26)) { displayedCoverURL = song.cover }
			}
		}
		.sheet(item: $shareFile) { AppShareSheet(items: [$0.url]) }
		.sheet(isPresented: $showLyricsAppearance) {
			LyricsAppearanceSheet(previewLine: lyrics.indices.contains(currentLyricIndex) ? lyrics[currentLyricIndex].text : song.title)
		}
		.sheet(isPresented: $showComments) { TrackCommentsView(song: song).id(song.playbackKey) }
		.accessibilityAction(.escape) { if showHandheldLyrics { showHandheldLyrics = false } else { onClose() } }
		.onChange(of: voiceOverEnabled) { _, on in if on { controlsIdleTask?.cancel(); areControlsHidden = false; automaticImmersion = false } }
		.onDisappear { controlsIdleTask?.cancel() }
	}

	private func showInitialLyricsIfNeeded(isWide: Bool) {
		guard isWide, hasLyrics, !didSelectInitialLyricsPanel else { return }
		didSelectInitialLyricsPanel = true; showLyrics = true
	}

	private func backgroundLayers(size: CGSize, geometry: GeometryProxy) -> some View {
		ZStack {
			if flowingBackgroundEnabled { FlowingBackgroundView(colors: flowingColors).equatable() } else {
				LinearGradient(colors: gradientColors, startPoint: .top, endPoint: .bottom)
				if !displayedCoverURL.isEmpty {
					WebImage(url: URL(string: displayedCoverURL)).resizable().scaledToFill()
						.frame(width: size.width + geometry.safeAreaInsets.leading + geometry.safeAreaInsets.trailing,
							   height: size.height + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom)
						.blur(radius: 60, opaque: true).opacity(0.55).transition(.opacity)
				}
				Color.black.opacity(0.18)
			}
		}.ignoresSafeArea(edges: .all)
	}

	@ViewBuilder
	private func phoneLayout(size: CGSize, topInset: CGFloat, bottomInset: CGFloat) -> some View {
		let hPad = min(max(size.width * 0.06, 24), 32), controlsH = min(max(size.height * 0.30, 260), 292)
		let artSize = max(72, min(size.width - hPad * 2, size.height - topInset - bottomInset - controlsH, 380))
		let hiding = showLyrics && hasLyrics && areControlsHidden
		VStack(spacing: 0) {
			Button(action: onClose) {
				Capsule().fill(.white.opacity(0.58)).frame(width: 38, height: 5).frame(width: 80, height: 44).contentShape(Rectangle())
			}.buttonStyle(.plain).accessibilityLabel("关闭播放器").padding(.top, topInset)
			ZStack(alignment: .top) {
				if showQueue { queueView(size: size, usesArtworkTransition: true).transition(panelContentTransition) }
				else if showLyrics && hasLyrics { lyricsModeView(size: size).transition(panelContentTransition) }
				else {
					VStack(spacing: 0) {
						Spacer(minLength: 0); artworkPlaceholder(size: artSize, panel: .artwork); Spacer(minLength: 0)
						songInfoRow.padding(.horizontal, hPad).padding(.bottom, 6)
					}.transition(panelContentTransition)
				}
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
			.overlayPreferenceValue(PlayerArtworkAnchorKey.self) { anchors in
				GeometryReader { geo in
					if let a = anchors[contentPanel] ?? anchors[.artwork] ?? anchors[.lyrics] ?? anchors[.queue] { movingArtwork(in: geo[a]) }
				}.allowsHitTesting(false).accessibilityHidden(true)
			}
			VStack(spacing: 0) {
				if showLyrics && hasTranslation {
					HStack { Spacer(); translationToggleButton() }.padding(.horizontal, hPad).padding(.bottom, 4).transition(.opacity.combined(with: .move(edge: .bottom)))
				}
				progressSection().padding(.horizontal, hPad)
				playerControls.padding(.top, 16)
				bottomBar.padding(.horizontal, hPad).padding(.top, 22).padding(.bottom, bottomInset > 0 ? bottomInset : 16)
			}
			.fixedSize(horizontal: false, vertical: true)
			.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if $0.isFinite && $0 > 0 { measuredPhoneControlsHeight = $0 } }
			.opacity(hiding ? 0 : 1).frame(height: hiding ? 0 : measuredPhoneControlsHeight, alignment: .bottom)
			.clipped().allowsHitTesting(!hiding)
			.simultaneousGesture(TapGesture().onEnded { revealControlsTemporarily() }, including: showLyrics && hasLyrics ? .all : .subviews)
		}
	}

	private func artworkPlaceholder(size: CGFloat, panel: PlayerContentPanel) -> some View {
		Color.clear.frame(width: size, height: size).anchorPreference(key: PlayerArtworkAnchorKey.self, value: .bounds) { [panel: $0] }
	}

	private func movingArtwork(in frame: CGRect) -> some View {
		let expanded = contentPanel == .artwork, queue = contentPanel == .queue
		return artworkImage.frame(width: frame.width, height: frame.height)
			.clipShape(RoundedRectangle(cornerRadius: queue ? 8 : 12, style: .continuous))
			.shadow(color: .black.opacity(expanded ? 0.4 : (queue ? 0.35 : 0.3)), radius: expanded ? 26 : (queue ? 8 : 10), x: 0, y: expanded ? 13 : (queue ? 4 : 5))
			.scaleEffect(expanded && !isPlaying ? 0.86 : 1).position(x: frame.midX, y: frame.midY)
			.animation(reduceMotion ? nil : panelAnimation, value: frame)
			.animation(reduceMotion ? nil : panelAnimation, value: contentPanel)
			.animation(reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.82), value: isPlaying)
	}

	private func lyricsModeView(size: CGSize) -> some View {
		let hPad = min(max(size.width * 0.06, 24), 32), art = min(max(size.width * 0.18, 72), 82)
		return VStack(spacing: 0) {
			HStack(spacing: 10) {
				artworkPlaceholder(size: art, panel: .lyrics)
				trackTitles(titleFont: .system(size: 14, weight: .semibold), artistFont: .system(size: 14)).frame(maxWidth: .infinity, alignment: .leading)
				playerHeaderActions
			}.padding(.horizontal, hPad).padding(.vertical, 15)
			lyricsScrollView(size: size).contentShape(Rectangle()).simultaneousGesture(TapGesture().onEnded { revealControlsTemporarily() })
		}
	}

	private func queueView(size: CGSize, usesArtworkTransition: Bool = false, textScale: CGFloat = 1, showsHeaderActions: Bool = true) -> some View {
		VStack(spacing: 0) {
			HStack(spacing: 12) {
				if usesArtworkTransition { artworkPlaceholder(size: 52, panel: .queue) }
				else { artworkImage.frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous)).shadow(color: .black.opacity(0.35), radius: 8, y: 4) }
				trackTitles(titleFont: .system(size: 16 * textScale, weight: .semibold), artistFont: .system(size: 14 * textScale), spacing: 2)
				Spacer(minLength: 8)
				if showsHeaderActions { playerHeaderActions }
			}.padding(.horizontal, 22).padding(.top, 10)
			HStack(spacing: 10) { modeCapsules(spacing: 10); Spacer() }.padding(.horizontal, 22).padding(.top, 16)
			HStack { Text("接下来播放").font(.system(size: 20 * textScale, weight: .bold)).foregroundColor(.white); Spacer() }.padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 6)
			queueList(textScale: textScale)
		}
	}

	private func modeCapsules(spacing: CGFloat) -> some View {
		HStack(spacing: spacing) {
			playbackModeCapsule(.shuffle, "shuffle", "随机播放")
			playbackModeCapsule(.repeatAll, "repeat", "列表循环")
			playbackModeCapsule(.repeatOne, "repeat.1", "单曲循环")
		}
	}

	private func playbackModeCapsule(_ mode: PlaybackMode, _ icon: String, _ label: LocalizedStringKey) -> some View {
		let active = playbackModeIconName == icon
		return Button {
			lightImpact(); if let onSelectPlaybackMode { onSelectPlaybackMode(mode) } else { onTogglePlaybackMode() }
		} label: {
			Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundColor(active ? .black : .white)
				.frame(width: 62, height: 34).background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(active ? .white : .white.opacity(0.14)))
		}.buttonStyle(.plain).accessibilityLabel(Text(label)).accessibilityAddTraits(active ? .isSelected : [])
	}

	private var queueDisplayBase: Int {
		guard let idx = playlist.firstIndex(where: { $0.id == song.id }) else { return 0 }
		return idx + 1 < playlist.count ? idx + 1 : 0
	}
	private var queueDisplayItems: [MusicItem] { queueDisplayBase < playlist.count ? Array(playlist[queueDisplayBase...]) : [] }

	private func queueList(textScale: CGFloat = 1) -> some View {
		List {
			ForEach(queueDisplayItems) { item in
				Button { onSelectPlaylistItem(item) } label: {
					HStack(spacing: 12) {
						WebImage(url: URL(string: item.cover)).resizable().scaledToFill().frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
						VStack(alignment: .leading, spacing: 3) {
							Text(item.title).font(.system(size: 16 * textScale, weight: .medium)).foregroundColor(.white).lineLimit(1).marquee()
							Text(item.artist).font(.system(size: 13 * textScale)).foregroundColor(.white.opacity(0.55)).lineLimit(1).marquee()
						}
						Spacer()
					}.padding(.vertical, 3).contentShape(Rectangle())
				}.buttonStyle(.plain).listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 2, leading: 22, bottom: 2, trailing: 16))
			}.onMove { onMovePlaylistItem?(IndexSet($0.map { $0 + queueDisplayBase }), $1 + queueDisplayBase) }
		}.listStyle(.plain).scrollContentBackground(.hidden).scrollIndicators(.hidden).environment(\.editMode, .constant(.active))
	}

	private func handheldLyrics(size: CGSize) -> some View {
		VStack(spacing: 0) {
			HStack {
				Button { showHandheldLyrics = false } label: { Label("返回播放器", systemImage: "chevron.backward").labelStyle(.iconOnly).frame(width: 44, height: 44) }
				Spacer()
				if hasTranslation { translationToggleButton() }
				Button { showLyricsAppearance = true } label: { Label("歌词外观", systemImage: "textformat.size").labelStyle(.iconOnly).frame(width: 44, height: 44) }
				Button(action: onPlayPause) { Label(isPlaying ? "暂停" : "播放", systemImage: isPlaying ? "pause.fill" : "play.fill").labelStyle(.iconOnly).frame(width: 44, height: 44) }
			}.font(.headline).foregroundStyle(.white).buttonStyle(.plain).padding(.horizontal, 16)
			if hasLyrics {
				FluidLyricsScrollView(lyrics: lyrics, currentTime: currentTime, isPlaying: isPlaying, showTranslation: showTranslation,
					fontSize: handheldFontSize * min(max(size.width / 430, 1), 1.5), centered: true, onSeek: onSeek).readableContent(maxWidth: 900)
			} else {
				VStack(spacing: 8) {
					Text(song.title).font(.largeTitle.bold())
					Text(song.artist).font(.title3).foregroundStyle(.white.opacity(0.75))
				}.foregroundStyle(.white).multilineTextAlignment(.center).padding(.horizontal).frame(maxWidth: .infinity, maxHeight: .infinity)
			}
		}.background(.black.opacity(0.36))
	}

	private func lyricsScrollView(size: CGSize, usesSplitLayout: Bool = false) -> some View {
		let base = usesSplitLayout ? min(max(size.width * 0.09, 44), 56) : min(max(size.width * 0.082, 28), 44)
		return FluidLyricsScrollView(lyrics: lyrics, currentTime: currentTime, isPlaying: isPlaying, showTranslation: showTranslation,
			fontSize: base * lyricDynamicScale, onSeek: onSeek, onUserInteract: { revealControlsTemporarily() })
	}

	private func compactLandscapePlayer(size: CGSize, insets: EdgeInsets) -> some View {
		let colW = min(size.width * 0.4, 340), cover = max(64, min(colW - 16, size.height - insets.top - insets.bottom - 80))
		return VStack(spacing: 4) {
			HStack {
				Button(action: onClose) { Label("关闭播放器", systemImage: "chevron.down").labelStyle(.iconOnly).frame(width: 44, height: 44) }
				Spacer()
				if showQueue { modeCapsules(spacing: 6) } else if showLyrics && hasTranslation { translationToggleButton() }
			}.foregroundStyle(.white).buttonStyle(.plain)
			HStack(spacing: 18) {
				Group {
					if showQueue { queueList() }
					else if showLyrics && hasLyrics { lyricsScrollView(size: CGSize(width: colW, height: size.height)) }
					else { artworkImage.frame(width: cover, height: cover).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).shadow(color: .black.opacity(0.25), radius: 12, y: 5) }
				}.frame(width: colW)
				VStack(spacing: 10) { songInfoRow; progressSection(); playerControls; bottomBar }.frame(maxWidth: .infinity)
			}.frame(maxWidth: .infinity, maxHeight: .infinity)
		}.padding(.horizontal, 20).padding(.top, insets.top).padding(.bottom, insets.bottom + 8)
	}

	private func iPadSplitLayout(size: CGSize, topPadding: CGFloat, bottomPadding: CGFloat, allowsImmersion: Bool) -> some View {
		let immersed = allowsImmersion && (immersionMode == .always || (immersionMode == .manual ? manualImmersion : automaticImmersion))
		let autoEnter = allowsImmersion && immersionMode == .automatic && isPlaying && !immersed && !showQueue && !showComments && !showLyricsAppearance && !isScrubbing && !voiceOverEnabled && !isTouchingSplitPlayer
		let showsLyrics = (immersed || showLyrics) && hasLyrics && !showQueue, showsSide = showsLyrics || showQueue
		let colW = showsSide ? size.width * 0.45 : min(size.width, 560)
		let scale = min(max(min(size.width / 1024, size.height / 768), 1), 1.35), inset = min(40, colW * 0.08)
		let availH = size.height - topPadding - bottomPadding, titleH = (splitTitleFontSize + splitArtistFontSize) * scale * 1.3
		let maxCover = max(72, min(colW - inset * 2, availH - titleH - 92))
		let coverSize = immersed ? maxCover : min(maxCover, max(72, availH - titleH - 296), 390)

		return HStack(spacing: 0) {
			VStack(alignment: .leading, spacing: 0) {
				Spacer(minLength: 0)
				Color.clear.frame(height: coverSize)
					.overlay(alignment: immersed ? .topLeading : .top) {
						artworkImage.frame(width: maxCover, height: maxCover).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
							.shadow(color: .black.opacity(0.35), radius: 20, y: 10)
							.scaleEffect(coverSize / maxCover * (isPlaying || immersed ? 1 : 0.90), anchor: immersed ? .topLeading : .top)
							.frame(width: coverSize, height: coverSize, alignment: immersed ? .topLeading : .top).contentShape(Rectangle())
							.onLongPressGesture { if allowsImmersion && immersionMode == .manual { toggleImmersion() } }
							.onTapGesture { if allowsImmersion && immersionMode == .automatic { automaticImmersion = false } }
							.accessibilityHidden(true)
					}.padding(.bottom, immersed ? 16 : 22)
				HStack {
					trackTitles(titleFont: .system(size: splitTitleFontSize * scale, weight: .bold), artistFont: .system(size: splitArtistFontSize * scale), artistOpacity: 0.76, spacing: 4).accessibilityElement(children: .combine)
					if !immersed { favoriteButton }
				}
				Spacer(minLength: immersed ? 0 : 12)
				if !immersed { progressSection(fontSize: 14 * scale); playerControls.frame(maxWidth: .infinity).padding(.vertical, 8); bottomBar }
			}.padding(.horizontal, inset).padding(.top, topPadding + 56).padding(.bottom, bottomPadding + 16).frame(width: colW)
			if showsSide {
				let panel = CGSize(width: size.width - colW, height: size.height)
				if showQueue { queueView(size: panel, textScale: 1.15 * scale, showsHeaderActions: false).padding(.top, topPadding + 52).padding(.bottom, bottomPadding) }
				else {
					VStack(alignment: .trailing, spacing: 0) {
						lyricsScrollView(size: panel, usesSplitLayout: true)
						if hasTranslation { translationToggleButton(fontSize: 16 * scale).padding(.trailing, inset) }
					}.padding(.top, topPadding + 52).padding(.bottom, bottomPadding + 16)
				}
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.overlay(alignment: .top) {
			HStack(spacing: 12) {
				Button(action: onClose) { Label("关闭播放器", systemImage: "chevron.down") }
				Spacer()
				if allowsImmersion && immersionMode != .always {
					Button(action: toggleImmersion) { Label(immersed ? "退出沉浸模式" : "进入沉浸模式", systemImage: immersed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") }
				}
				trackMenu(showsImmersionOptions: allowsImmersion)
			}.font(.headline).labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle).controlSize(.large).tint(.white).padding(.horizontal, 24).padding(.top, topPadding + 4)
		}
		.onChange(of: immersionMode) { _, m in automaticImmersion = false; if m == .always || (m == .manual && manualImmersion) { showQueue = false } }
		.onChange(of: song.playbackKey) { _, _ in automaticImmersion = false }
		.simultaneousGesture(DragGesture(minimumDistance: 10).updating($isTouchingSplitPlayer) { _, t, _ in t = true })
		.task(id: autoEnter ? song.playbackKey : nil) { guard autoEnter else { return }; do { try await Task.sleep(for: .seconds(5)); automaticImmersion = true } catch {} }
		.animation(reduceMotion ? nil : panelAnimation, value: immersed)
	}

	private func toggleImmersion() {
		switch immersionMode { case .manual: manualImmersion.toggle(); case .automatic: automaticImmersion.toggle(); case .always: return }
		showQueue = false
	}

	private struct AirPlayRoutePickerButton: UIViewRepresentable {
		func makeUIView(context: Context) -> AVRoutePickerView { let v = AVRoutePickerView(); v.tintColor = .white; v.activeTintColor = .white; return v }
		func updateUIView(_ v: AVRoutePickerView, context: Context) { v.tintColor = .white; v.activeTintColor = .white }
	}

	private var artworkImage: some View {
		WebImage(url: URL(string: song.cover)) { $0.resizable().scaledToFill() } placeholder: {
			Rectangle().fill(LinearGradient(colors: [.white.opacity(0.18), .white.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing))
				.overlay { Image(systemName: "music.note").resizable().scaledToFit().foregroundStyle(.white.opacity(0.55)).scaleEffect(0.36) }
		}.transition(.fade(duration: 0.2))
	}

	private func trackTitles(titleFont: Font, artistFont: Font, artistOpacity: Double = 0.6, spacing: CGFloat = 3) -> some View {
		VStack(alignment: .leading, spacing: spacing) {
			Text(song.title).font(titleFont).foregroundColor(.white).lineLimit(1).marquee()
			Text(song.artist).font(artistFont).foregroundColor(.white.opacity(artistOpacity)).lineLimit(1).marquee()
		}.allowsHitTesting(false)
	}

	private var songInfoRow: some View {
		HStack(spacing: 10) {
			trackTitles(titleFont: .title2.weight(.bold), artistFont: .body, artistOpacity: 0.72).frame(maxWidth: .infinity, alignment: .leading)
			playerHeaderActions
		}
	}

	private var favoriteButton: some View {
		Button {
			if let existing = favoriteMusicItems.first(where: { $0.musicKey == song.favoriteKey }) { modelContext.delete(existing) }
			else { modelContext.insert(FavoriteMusicEntity(item: song)) }
		} label: {
			Label(isFavorite ? "取消收藏" : "收藏", systemImage: isFavorite ? "heart.fill" : "heart").labelStyle(.iconOnly).font(.body.weight(.semibold)).foregroundStyle(.white)
				.frame(width: 34, height: 34).background(.white.opacity(0.16), in: Circle()).frame(width: 48, height: 48).contentShape(.interaction, Rectangle())
		}.buttonStyle(.plain).accessibilityAddTraits(isFavorite ? .isSelected : []).accessibilityIdentifier("player.favorite")
	}

	private func trackMenu(showsImmersionOptions: Bool = false) -> some View {
		PlayerTrackMenu(song: song, isDownloaded: isDownloaded, immersionMode: showsImmersionOptions ? immersionMode : nil) { action in
			switch action {
			case .handheldLyrics: showHandheldLyrics = true; case .lyricsAppearance: showLyricsAppearance = true
			case .download: transferCurrentTrack(sharing: false); case .video: openBilibiliVideo()
			case .comments: showComments = true; case .share: transferCurrentTrack(sharing: true)
			case .immersion(let mode): immersionMode = mode
			}
		}.frame(width: 48, height: 48)
	}

	private var playerHeaderActions: some View { HStack(spacing: 4) { favoriteButton; trackMenu() }.fixedSize() }

	private func progressSection(fontSize: CGFloat = 11) -> some View {
		let dur = duration.isFinite ? max(duration, 0) : 0, cur = displayedTime.isFinite ? max(displayedTime, 0) : 0
		return VStack(spacing: 8) {
			GeometryReader { geo in
				let w = geo.size.width, safeDur = max(dur, 1), p = max(0, min(1, cur / safeDur))
				ZStack(alignment: .leading) {
					Capsule().fill(Color.white.opacity(0.22))
					Capsule().fill(Color.white).frame(width: max(0, w * p))
					if isScrubbing { Circle().fill(Color.white).frame(width: 12, height: 12).offset(x: max(-2, min(w - 10, w * p - 6))) }
				}
				.frame(height: isScrubbing ? 9 : 4.5).frame(maxHeight: .infinity).contentShape(Rectangle())
				.gesture(DragGesture(minimumDistance: 0)
					.onChanged { v in guard w > 0 else { return }; if !isScrubbing { isScrubbing = true; scrubTime = currentTime }; scrubTime = max(0, min(safeDur, v.location.x / w * safeDur)) }
					.onEnded { v in guard w > 0 else { isScrubbing = false; return }; let t = max(0, min(safeDur, v.location.x / w * safeDur)); scrubTime = t; onSeek(t); isScrubbing = false })
			}.frame(height: 24).animation(.easeOut(duration: 0.15), value: isScrubbing)
			HStack { Text(ListeningTimeService.formatMMSS(cur)); Spacer(); Text("-" + ListeningTimeService.formatMMSS(max(0, dur - cur))) }
				.font(.system(size: fontSize, weight: .medium).monospacedDigit()).foregroundColor(.white.opacity(0.68))
		}
		.accessibilityElement(children: .ignore).accessibilityLabel("播放进度")
		.accessibilityValue("\(ListeningTimeService.formatMMSS(cur)) / \(ListeningTimeService.formatMMSS(dur))")
		.accessibilityAdjustableAction { dir in
			guard duration.isFinite, duration > 0 else { return }
			let base = currentTime.isFinite ? currentTime : 0
			switch dir { case .increment: onSeek(min(duration, base + 5)); case .decrement: onSeek(max(0, base - 5)); @unknown default: break }
		}
	}

	private var playerControls: some View {
		HStack(spacing: 32) {
			transportButton("backward.end.fill", 28, .semibold, 64, "上一首", onPrevious)
			transportButton(isPlaying ? "pause.fill" : "play.fill", 52, .medium, 72, isPlaying ? "暂停" : "播放", onPlayPause)
			transportButton("forward.end.fill", 28, .semibold, 64, "下一首", onNext)
		}.buttonStyle(.plain).foregroundColor(.white)
	}

	private func transportButton(_ icon: String, _ fontSize: CGFloat, _ weight: Font.Weight, _ box: CGFloat, _ label: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
		Button(action: action) { Image(systemName: icon).font(.system(size: fontSize, weight: weight)).frame(width: box, height: box).contentShape(Rectangle()) }.accessibilityLabel(label)
	}

	private var bottomBar: some View {
		HStack(spacing: 0) {
			Button(action: toggleLyrics) {
				Image(systemName: showLyrics ? "quote.bubble.fill" : "quote.bubble").font(.system(size: 19, weight: .medium))
					.foregroundColor(showLyrics ? .black : .white).opacity(hasLyrics ? 1 : 0.3).frame(width: 44, height: 44)
					.background { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white).frame(width: 40, height: 32).opacity(showLyrics ? 1 : 0) }.contentShape(Rectangle())
			}.buttonStyle(BottomBarIconStyle()).accessibilityLabel("歌词").accessibilityAddTraits(showLyrics ? .isSelected : []).disabled(!hasLyrics)
			Spacer(); AirPlayRoutePickerButton().frame(width: 44, height: 44); Spacer()
			Button(action: toggleQueue) {
				Image(systemName: "list.bullet").font(.system(size: 19, weight: .medium)).foregroundColor(showQueue ? .black : .white).frame(width: 44, height: 44)
					.background { Circle().fill(.white).frame(width: 36, height: 36).opacity(showQueue ? 1 : 0) }.contentShape(Rectangle())
			}.buttonStyle(BottomBarIconStyle()).accessibilityLabel("接下来播放").accessibilityAddTraits(showQueue ? .isSelected : [])
		}.padding(.horizontal, 8)
	}

	private struct BottomBarIconStyle: ButtonStyle {
		@Environment(\.accessibilityReduceMotion) private var reduceMotion
		func makeBody(configuration: Configuration) -> some View {
			configuration.label.scaleEffect(configuration.isPressed && !reduceMotion ? 0.92 : 1)
				.opacity(configuration.isPressed ? 0.72 : 1).animation(.spring(response: 0.26, dampingFraction: 0.85), value: configuration.isPressed)
		}
	}

	private func translationToggleButton(fontSize: CGFloat = 13) -> some View {
		let side = max(30, fontSize * 2.3)
		return Button { lightImpact(); withAnimation(reduceMotion ? nil : lyricTranslationAnimation) { showTranslation.toggle() } } label: {
			Text("译").font(.system(size: fontSize, weight: .bold)).foregroundColor(showTranslation ? .black : .white)
				.frame(width: side, height: side).background(showTranslation ? Color.white : Color.white.opacity(0.15)).clipShape(Circle())
		}.buttonStyle(.plain).accessibilityLabel(showTranslation ? "隐藏翻译" : "显示翻译")
	}

	private func lightImpact() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }

	private func toggleLyrics() {
		guard hasLyrics else { return }
		lightImpact(); controlsIdleTask?.cancel()
		withAnimation(panelAnimation) { showLyrics.toggle(); if showLyrics { showQueue = false }; areControlsHidden = false }
		if showLyrics { revealControlsTemporarily() }
	}

	private func toggleQueue() {
		lightImpact()
		withAnimation(panelAnimation) { showQueue.toggle(); if showQueue { showLyrics = false; controlsIdleTask?.cancel(); areControlsHidden = false } }
	}

	private func revealControlsTemporarily() {
		if areControlsHidden { withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.92)) { areControlsHidden = false } }
		controlsIdleTask?.cancel()
		guard showLyrics, hasLyrics, !voiceOverEnabled else { return }
		controlsIdleTask = Task {
			try? await Task.sleep(nanoseconds: 4_000_000_000)
			guard !Task.isCancelled else { return }
			await MainActor.run { if showLyrics && hasLyrics { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.32)) { areControlsHidden = true } } }
		}
	}

	private func dismissGesture(size: CGSize, isWide: Bool) -> some Gesture {
		DragGesture(minimumDistance: 10)
			.onChanged { v in
				guard !isWide, !showHandheldLyrics, (!showLyrics && !showQueue) || v.startLocation.y < 170 else { return }
				if v.translation.height > 0 && v.translation.height > abs(v.translation.width) { dragOffset = v.translation.height }
			}
			.onEnded { _ in
				guard !isWide, !showHandheldLyrics else { return }
				if dragOffset > size.height * 0.18 { dragOffset = 0; onClose() }
				else { withAnimation(.interactiveSpring(response: 0.3, dampingFraction: 0.8)) { dragOffset = 0 } }
			}
	}

	private func updateMaskColor(from coverURLString: String, isDark: Bool) async {
		guard let encoded = coverURLString.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed), let url = URL(string: encoded) else { gradientColors = Self.defaultGradient; return }
		do {
			let image: UIImage?
			if let cached = SDImageCache.shared.imageFromCache(forKey: SDWebImageManager.shared.cacheKey(for: url)) { image = cached }
			else { let (data, _) = try await URLSession.shared.data(from: url); image = UIImage(data: data) }
			guard let image, !Task.isCancelled else { if !Task.isCancelled { gradientColors = Self.defaultGradient }; return }
			let extracted = await Task.detached(priority: .utility) { (image.averageColor, AlbumPalette.flowingColors(from: image, isDark: isDark)) }.value
			guard !Task.isCancelled, let uiColor = extracted.0 else { if !Task.isCancelled { gradientColors = Self.defaultGradient }; return }
			let top = uiColor.adjustedHSB(saturation: 1.20, brightness: 1.10, minBrightness: 0.45), bottom = uiColor.adjustedHSB(saturation: 1.00, brightness: 0.62, maxBrightness: 0.38)
			withAnimation(.easeInOut(duration: 0.26)) { gradientColors = [Color(top), Color(bottom)] }
			if let palette = extracted.1 { flowingColors = palette.map(Color.init) }
		} catch { if !Task.isCancelled { gradientColors = Self.defaultGradient } }
	}

	private func refreshDownloadStatus() { downloadStatus.setDownloaded(MusicDownloadService.existingDownloadedFileURL(for: song) != nil, for: song) }

	private func transferCurrentTrack(sharing: Bool) {
		let requested = song
		Task {
			do {
				let url = try await MusicDownloadService.downloadSongFile(for: requested)
				await MainActor.run {
					downloadStatus.setDownloaded(true, for: requested)
					if sharing { shareFile = PlayerShareFile(url: url) }
					else { AlertKitAPI.present(title: "下载成功", icon: .done, style: .iOS17AppleMusic, haptic: .success) }
				}
			} catch {
				await MainActor.run { AlertKitAPI.present(title: sharing ? "分享失败" : "下载失败：\(error.localizedDescription)", icon: .error, style: .iOS17AppleMusic, haptic: .error) }
			}
		}
	}

	private func openBilibiliVideo() {
		guard !song.bvLink.isEmpty else { return }
		if !song.bvId.isEmpty, let deep = URL(string: "bilibili://video/\(song.bvId)"), UIApplication.shared.canOpenURL(deep) { UIApplication.shared.open(deep); return }
		if let url = URL(string: song.bvLink) { UIApplication.shared.open(url) }
	}
}

private struct PlayerShareFile: Identifiable { let id = UUID(); let url: URL }

private enum LyricTimingEngine {
	static func lineDuration(at index: Int, in lyrics: [LRCLine]) -> Double {
		guard lyrics.indices.contains(index) else { return 1 }
		if let last = lyrics[index].words.last { return max(0, last.endTime - lyrics[index].timeInSeconds) }
		let start = lyrics[index].timeInSeconds
		let available = max((index + 1 < lyrics.count ? lyrics[index + 1].timeInSeconds : start + 8) - start, 0.4)
		let natural = lyrics[index].text.reduce(0.0) { $0 + ($1.isWhitespace ? 0.3 : (isCJK($1) ? 3 : 1)) * 0.115 }
		return min(available, max(natural, 0.2) * 1.35 + 0.4)
	}
	private static func isCJK(_ c: Character) -> Bool {
		c.unicodeScalars.contains { switch $0.value { case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF: true; default: false } }
	}
}

struct InterludeDots: View {
	let elapsed, duration: Double; let isPlaying: Bool
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var sampledElapsed: Double = 0; @State private var sampleUptime = ProcessInfo.processInfo.systemUptime

	var body: some View {
		let paused = !isPlaying || reduceMotion || !elapsed.isFinite || !duration.isFinite || duration <= 0 || elapsed >= duration
		TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused)) { _ in
			let interp = isPlaying && !reduceMotion && elapsed == sampledElapsed ? min(max(ProcessInfo.processInfo.systemUptime - sampleUptime, 0), 0.35) : 0
			let seg = duration.isFinite && duration > 0 ? duration / 3 : 0, cur = elapsed.isFinite ? max(elapsed + interp, 0) : 0
			HStack(spacing: 12) {
				ForEach(0..<3, id: \.self) { i in
					let p = seg > 0 ? min(max((cur - Double(i) * seg) / seg, 0), 1) : 0, g = reduceMotion ? 0.6 : sin(p * .pi / 2)
					Circle().fill(.white.opacity(0.3 + g * 0.7)).frame(width: 18, height: 18).scaleEffect(reduceMotion ? 1 : 0.8 + g * 0.2)
				}
			}.frame(height: 40).transaction { $0.animation = nil; $0.disablesAnimations = true }
		}
		.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .ignore).accessibilityLabel("间奏")
		.onChange(of: elapsed, initial: true) { _, v in sampledElapsed = v; sampleUptime = ProcessInfo.processInfo.systemUptime }
		.onChange(of: isPlaying) { _, _ in sampleUptime = ProcessInfo.processInfo.systemUptime }
	}
}

private let hydrateLyricLineSpacing: CGFloat = 34, hydrateLyricTopPadding: CGFloat = 80
private let lyricTranslationAnimation = Animation.smooth(duration: 0.38)

struct LyricLayoutMetrics: Equatable {
	private(set) var heights, positions: [CGFloat]; let spacing: CGFloat
	init(count: Int, spacing: CGFloat = 34) {
		let n = max(0, count), s = spacing.isFinite ? spacing : 34
		self.spacing = s; heights = Array(repeating: 0, count: n); positions = (0..<n).map { CGFloat($0) * s }
	}
	@discardableResult
	mutating func update(_ measurements: [Int: CGFloat]) -> Bool {
		var changed = false
		for (i, h) in measurements where heights.indices.contains(i) {
			guard h.isFinite, h > 0, abs(heights[i] - h) > 0.5 else { continue }
			heights[i] = h; changed = true
		}
		guard changed else { return false }
		var pos: CGFloat = 0
		for i in heights.indices { positions[i] = pos; pos += heights[i] + spacing }
		return true
	}
	func height(at index: Int) -> CGFloat { heights.indices.contains(index) ? heights[index] : 0 }
	func position(at index: Int) -> CGFloat { positions.indices.contains(index) ? positions[index] : 0 }

	/// Updates both original and translated metrics without boolean short-circuiting.
	@discardableResult
	static func updatePair(original: inout LyricLayoutMetrics, translated: inout LyricLayoutMetrics,
						   originalHeights: [Int: CGFloat], translationHeights: [Int: CGFloat]) -> Bool {
		let origChanged = original.update(originalHeights)
		var combined = originalHeights
		for (i, h) in translationHeights where combined[i] != nil { combined[i, default: 0] += h }
		let transChanged = translated.update(combined)
		return origChanged || transChanged
	}
}

private struct LyricHeightPreferenceKey: PreferenceKey {
	struct Measurements: Equatable { var original: [Int: CGFloat] = [:]; var translation: [Int: CGFloat] = [:] }
	static var defaultValue: Measurements { Measurements() }
	static func reduce(value: inout Measurements, nextValue: () -> Measurements) {
		let n = nextValue()
		value.original.merge(n.original, uniquingKeysWith: { _, v in v })
		value.translation.merge(n.translation, uniquingKeysWith: { _, v in v })
	}
}

private struct LyricScrollGeometry: Equatable { var contentOffset: CGFloat = 0; var contentSize: CGSize = .zero }
private struct LyricScrollGeometryPreferenceKey: PreferenceKey {
	static var defaultValue: LyricScrollGeometry { LyricScrollGeometry() }
	static func reduce(value: inout LyricScrollGeometry, nextValue: () -> LyricScrollGeometry) { value = nextValue() }
}

private struct ScrollViewResolver: UIViewRepresentable {
	let onResolve: (UIScrollView) -> Void
	func makeUIView(context: Context) -> ResolverView { let v = ResolverView(); v.isUserInteractionEnabled = false; v.onResolve = onResolve; return v }
	func updateUIView(_ v: ResolverView, context: Context) { v.onResolve = onResolve; v.resolve() }
	final class ResolverView: UIView {
		var onResolve: ((UIScrollView) -> Void)?; private weak var resolved: UIScrollView?
		override func didMoveToSuperview() { super.didMoveToSuperview(); resolve() }
		override func didMoveToWindow() { super.didMoveToWindow(); resolve() }
		func resolve() {
			guard resolved == nil else { return }
			DispatchQueue.main.async { [weak self] in
				guard let self, self.resolved == nil else { return }
				var cur = self.superview
				while let v = cur { if let sv = v as? UIScrollView { self.resolved = sv; self.onResolve?(sv); return }; cur = v.superview }
			}
		}
	}
}

private struct FluidLyricsScrollView: View {
	private var appearance = LyricsAppearance()
	@AppStorage("mgaide.karaokeLyricsEnabled") private var karaokeEnabled = true
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	let lyrics: [LRCLine]; let currentTime: Double; let isPlaying, showTranslation: Bool
	let fontSize: CGFloat; let centered: Bool; let onSeek: (Double) -> Void; var onUserInteract: () -> Void = {}

	@State private var currentIndex: Int
	@State private var originalMetrics = LyricLayoutMetrics(count: 0); @State private var translatedMetrics = LyricLayoutMetrics(count: 0)
	@State private var pageOffset: CGFloat = 0; @State private var underlyingScrollView: UIScrollView?
	@State private var heightBeforeCurrent: CGFloat = 0; @State private var showingFullContent = false
	@State private var returnToPlaybackTask: Task<Void, Never>?; @State private var isShowingWaitingProgress = false
	@State private var pressedIndex: Int?; @State private var layoutRevision = 0
	@GestureState private var isDraggingLyrics = false; @State private var legacyScrollGeometry = LyricScrollGeometry()
	@Namespace private var lyricScrollSpace

	private var metrics: LyricLayoutMetrics { showTranslation ? translatedMetrics : originalMetrics }
	private var scrollAnchor: CGFloat { metrics.position(at: currentIndex) + (isShowingWaitingProgress ? 60 : 0) }
	private var effectiveFontSize: CGFloat { (fontSize.isFinite && fontSize > 0 ? fontSize : 28) * (appearance.scale.isFinite ? min(max(appearance.scale, 2.0 / 3.0), 2.0) : 1.0) }

	init(lyrics: [LRCLine], currentTime: Double, isPlaying: Bool, showTranslation: Bool, fontSize: CGFloat, centered: Bool = false,
		 onSeek: @escaping (Double) -> Void, onUserInteract: @escaping () -> Void = {}) {
		self.lyrics = lyrics; self.currentTime = currentTime; self.isPlaying = isPlaying; self.showTranslation = showTranslation
		self.fontSize = fontSize; self.centered = centered; self.onSeek = onSeek; self.onUserInteract = onUserInteract
		_currentIndex = State(initialValue: max(0, LRCParser.currentLineIndex(at: currentTime, in: lyrics)))
	}

	var body: some View {
		let active = metrics
		ZStack(alignment: .top) {
			placeholderScrollView
			GeometryReader { geo in
				let curPos = active.position(at: currentIndex), curH = active.height(at: currentIndex), scaledFont = effectiveFontSize
				ZStack(alignment: .topLeading) {
					if active.heights.count == lyrics.count {
						ForEach(lyrics.indices, id: \.self) { i in
							HydrateLyricLineView(props: LyricRowProps(
								line: lyrics[i], playbackTime: i == currentIndex ? currentTime : 0, isPlaying: i == currentIndex && isPlaying,
								karaokeEnabled: karaokeEnabled, showTranslation: showTranslation, centered: centered, isPressed: pressedIndex == i,
								isShowingWaitingProgress: isShowingWaitingProgress, showingFullContent: showingFullContent, index: i, currentIndex: currentIndex,
								layoutRevision: layoutRevision, fontSize: scaledFont, fontWeight: appearance.fontWeight, pageOffset: pageOffset,
								pageHeight: geo.size.height, lineHeight: active.height(at: i),
								translationHeight: max(0, translatedMetrics.height(at: i) - originalMetrics.height(at: i)),
								linePosition: active.position(at: i), currentLinePosition: curPos, currentLineHeight: curH
							)).equatable()
						}
						if currentIndex < lyrics.count - 1 && isShowingWaitingProgress {
							InterludeDots(elapsed: max(currentTime - lineEndTime(currentIndex), 0), duration: waitingDuration(after: currentIndex),
								isPlaying: isPlaying && abs(pageOffset) < geo.size.height).offset(y: 90).transition(.opacity)
						}
					}
				}.padding(.horizontal, 30).transformEffect(.init(translationX: 0, y: pageOffset))
			}.allowsHitTesting(false)
		}
		.clipped()
		.onAppear { resetLyrics() }.onDisappear { cancelReturnToPlayback() }
		.onChange(of: lyrics) { _, _ in resetLyrics() }.onChange(of: currentTime) { _, t in updatePlaybackState(for: t) }
		.onChange(of: currentIndex) { _, _ in updateScrollOffset() }
		.onChange(of: showTranslation) { _, _ in
			if showingFullContent { let a = scrollAnchor; withAnimation(reduceMotion ? nil : lyricTranslationAnimation) { pageOffset += a - heightBeforeCurrent; heightBeforeCurrent = a } }
			else { updateScrollOffset() }
		}
		.onChange(of: isShowingWaitingProgress) { _, _ in updateScrollOffset() }
		.onChange(of: showingFullContent) { _, s in if !s { updateScrollOffset() } }
		.onPreferenceChange(LyricHeightPreferenceKey.self) { updateMeasurements($0) }
	}

	@ViewBuilder private var placeholderScrollView: some View {
		if #available(iOS 18.0, *) {
			placeholderScrollContent
				.onScrollGeometryChange(for: CGFloat.self) { -$0.contentOffset.y + heightBeforeCurrent } action: { _, v in if showingFullContent { pageOffset = v } }
				.onScrollGeometryChange(for: CGSize.self) { $0.contentSize } action: { _, _ in updateScrollOffset() }
				.onScrollPhaseChange { _, phase in
					if phase == .tracking || phase == .interacting || phase == .decelerating { cancelReturnToPlayback(); if phase != .tracking { showingFullContent = true }; onUserInteract() }
					else if phase == .idle, showingFullContent { scheduleReturnToPlayback() }
				}
		} else {
			placeholderScrollContent
				.onChange(of: isDraggingLyrics) { _, drag in
					if drag { cancelReturnToPlayback(); showingFullContent = true; pageOffset = -legacyScrollGeometry.contentOffset + heightBeforeCurrent; onUserInteract() }
					else if showingFullContent { scheduleReturnToPlayback() }
				}
				.onPreferenceChange(LyricScrollGeometryPreferenceKey.self) { geo in
					let prev = legacyScrollGeometry; legacyScrollGeometry = geo
					if showingFullContent { pageOffset = -geo.contentOffset + heightBeforeCurrent; if !isDraggingLyrics && geo.contentOffset != prev.contentOffset { scheduleReturnToPlayback() } }
					if geo.contentSize != prev.contentSize { updateScrollOffset() }
				}
				.simultaneousGesture(DragGesture(minimumDistance: 4).updating($isDraggingLyrics) { _, d, _ in d = true })
		}
	}

	private var placeholderScrollContent: some View {
		LyricPlaceholderScrollContent(
			lyrics: lyrics, metrics: metrics, showTranslation: showTranslation,
			isShowingWaitingProgress: isShowingWaitingProgress, currentIndex: currentIndex,
			lyricScrollSpace: lyricScrollSpace, pressedIndex: $pressedIndex,
			onTapLine: { line in
				cancelReturnToPlayback(); onUserInteract(); updatePlaybackState(for: line.timeInSeconds)
				showingFullContent = false; onSeek(line.timeInSeconds); withAnimation(.easeOut) { updateScrollOffset() }
			},
			onResolveScrollView: { if underlyingScrollView !== $0 { underlyingScrollView = $0; updateScrollOffset() } }
		).equatable()
	}

	private func cancelReturnToPlayback() { returnToPlaybackTask?.cancel(); returnToPlaybackTask = nil }
	private func scheduleReturnToPlayback() {
		cancelReturnToPlayback()
		returnToPlaybackTask = Task { @MainActor in
			do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
			guard !Task.isCancelled else { return }
			showingFullContent = false; pageOffset = 0; layoutRevision += 1; updateScrollOffset(); returnToPlaybackTask = nil
		}
	}
	private func resetLyrics() {
		if originalMetrics.heights.count != lyrics.count { originalMetrics = LyricLayoutMetrics(count: lyrics.count); translatedMetrics = LyricLayoutMetrics(count: lyrics.count) }
		heightBeforeCurrent = 0; cancelReturnToPlayback(); currentIndex = max(0, LRCParser.currentLineIndex(at: currentTime, in: lyrics))
		pageOffset = 0; showingFullContent = false; pressedIndex = nil; updatePlaybackState(for: currentTime); layoutRevision += 1; updateScrollOffset()
	}
	private func updateMeasurements(_ m: LyricHeightPreferenceKey.Measurements) {
		var orig = originalMetrics, trans = translatedMetrics
		guard LyricLayoutMetrics.updatePair(original: &orig, translated: &trans, originalHeights: m.original, translationHeights: m.translation) else { return }
		originalMetrics = orig; translatedMetrics = trans; layoutRevision += 1
		if !showingFullContent { updateScrollOffset() }
	}
	private func updatePlaybackState(for time: Double) {
		let idx = max(0, LRCParser.currentLineIndex(at: time, in: lyrics))
		if idx != currentIndex { currentIndex = idx }
		let waiting = lyrics.indices.contains(idx) && idx + 1 < lyrics.count && waitingDuration(after: idx) > 5 && time >= lineEndTime(idx) && time <= lyrics[idx + 1].timeInSeconds
		if waiting != isShowingWaitingProgress { withAnimation(.smooth) { isShowingWaitingProgress = waiting } }
	}
	private func updateScrollOffset() {
		guard !showingFullContent, metrics.heights.indices.contains(currentIndex) else { return }
		let h = scrollAnchor; heightBeforeCurrent = h; pageOffset = 0
		if let sv = underlyingScrollView, sv.contentOffset.y != h { sv.contentOffset.y = h }
	}
	private func lineEndTime(_ i: Int) -> Double { lyrics.indices.contains(i) ? lyrics[i].timeInSeconds + LyricTimingEngine.lineDuration(at: i, in: lyrics) : 0 }
	private func waitingDuration(after i: Int) -> Double { lyrics.indices.contains(i) && i + 1 < lyrics.count ? max(lyrics[i + 1].timeInSeconds - lineEndTime(i), 0) : 0 }
}

private struct LyricPlaceholderScrollContent: View, Equatable {
	let lyrics: [LRCLine]; let metrics: LyricLayoutMetrics
	let showTranslation, isShowingWaitingProgress: Bool; let currentIndex: Int
	let lyricScrollSpace: Namespace.ID; @Binding var pressedIndex: Int?
	let onTapLine: (LRCLine) -> Void; let onResolveScrollView: (UIScrollView) -> Void

	static func == (lhs: Self, rhs: Self) -> Bool {
		lhs.lyrics == rhs.lyrics && lhs.metrics == rhs.metrics && lhs.showTranslation == rhs.showTranslation
			&& lhs.isShowingWaitingProgress == rhs.isShowingWaitingProgress && lhs.currentIndex == rhs.currentIndex
	}

	var body: some View {
		ScrollView(.vertical, showsIndicators: false) {
			if metrics.heights.count == lyrics.count {
				VStack(spacing: hydrateLyricLineSpacing) {
					Color.clear.frame(height: hydrateLyricTopPadding - hydrateLyricLineSpacing)
					ForEach(lyrics.indices, id: \.self) { i in
						Button { onTapLine(lyrics[i]) } label: {
							RoundedRectangle(cornerRadius: 10).fill(Color.clear).frame(maxWidth: .infinity).frame(height: metrics.height(at: i)).contentShape(RoundedRectangle(cornerRadius: 10))
						}
						.buttonStyle(HydrateLyricPressStyle(index: i, pressedIndex: $pressedIndex))
						.accessibilityLabel(lyrics[i].text).accessibilityValue(showTranslation ? lyrics[i].translationText ?? "" : "").accessibilityHint("跳转到这句歌词")
						if isShowingWaitingProgress && currentIndex == i { Color.clear.frame(height: 34) }
					}
					Color.clear.frame(height: 450)
				}
				.background { ScrollViewResolver(onResolve: onResolveScrollView) }
				.background {
					if #unavailable(iOS 18.0) {
						GeometryReader { Color.clear.preference(key: LyricScrollGeometryPreferenceKey.self, value: LyricScrollGeometry(contentOffset: -$0.frame(in: .named(lyricScrollSpace)).minY, contentSize: $0.size)) }
					}
				}
			}
		}.coordinateSpace(name: lyricScrollSpace)
	}
}

private struct HydrateLyricPressStyle: ButtonStyle {
	let index: Int; @Binding var pressedIndex: Int?
	func makeBody(configuration: Configuration) -> some View {
		configuration.label.onChange(of: configuration.isPressed, initial: true) { _, p in if p { pressedIndex = index } else if pressedIndex == index { pressedIndex = nil } }
	}
}

private struct KaraokeLyricText: View {
	let line: LRCLine; let playbackTime: Double; let isPlaying: Bool
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var sampleUptime = ProcessInfo.processInfo.systemUptime; @State private var timedText: Text?
	var body: some View {
		TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isPlaying || reduceMotion)) { _ in
			let elapsed = isPlaying && !reduceMotion ? min(max(ProcessInfo.processInfo.systemUptime - sampleUptime, 0), 0.35) : 0
			if #available(iOS 18.0, *) { (timedText ?? Text(line.text)).textRenderer(KaraokeTextRenderer(time: playbackTime + elapsed)) }
			else if !line.words.isEmpty { line.words.reduce(Text("")) { Text("\($0)\(Text($1.text).foregroundColor(.white.opacity(0.32 + 0.68 * $1.progress(at: playbackTime + elapsed))))") } }
			else { Text(line.text) }
		}
		.accessibilityLabel(line.text)
		.onChange(of: line.id, initial: true) { _, _ in if #available(iOS 18.0, *) { timedText = KaraokeTextRenderer.text(for: line) }; sampleUptime = ProcessInfo.processInfo.systemUptime }
		.onChange(of: playbackTime) { _, _ in sampleUptime = ProcessInfo.processInfo.systemUptime }
		.onChange(of: isPlaying) { _, _ in sampleUptime = ProcessInfo.processInfo.systemUptime }
	}
}

@available(iOS 18.0, *) private struct KaraokeTimingAttribute: TextAttribute { let word: LRCWord }

@available(iOS 18.0, *)
struct KaraokeTextRenderer: TextRenderer {
	let time: Double
	static func text(for line: LRCLine) -> Text { line.words.reduce(Text("")) { Text("\($0)\(Text($1.text).customAttribute(KaraokeTimingAttribute(word: $1)))") } }
	func draw(layout: Text.Layout, in context: inout GraphicsContext) {
		for line in layout {
			for run in line {
				let p = run[KaraokeTimingAttribute.self]?.word.progress(at: time) ?? 1
				if p >= 1 { context.draw(run); continue }
				var dim = context; dim.opacity *= 0.32; dim.draw(run)
				guard p > 0 else { continue }
				var hi = context; let b = run.typographicBounds.rect, w = b.width * p
				hi.clip(to: Path(CGRect(x: run.layoutDirection == .rightToLeft ? b.maxX - w : b.minX, y: b.minY - 4, width: w, height: b.height + 8))); hi.draw(run)
			}
		}
	}
}

private struct LyricRowProps: Equatable {
	let line: LRCLine; let playbackTime: Double
	let isPlaying, karaokeEnabled, showTranslation, centered, isPressed, isShowingWaitingProgress, showingFullContent: Bool
	let index, currentIndex, layoutRevision: Int; let fontSize: CGFloat; let fontWeight: Font.Weight
	let pageOffset, pageHeight, lineHeight, translationHeight, linePosition, currentLinePosition, currentLineHeight: CGFloat
}

private struct HydrateLyricLineView: View, Equatable {
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	let props: LyricRowProps; @State private var offset: CGFloat = 0; @State private var cascadeTask: Task<Void, Never>?
	static func == (lhs: Self, rhs: Self) -> Bool { lhs.props == rhs.props }

	var body: some View {
		let p = props, blurR = isVisible ? lyricBlurRadius : 0
		HStack {
			VStack(alignment: p.centered ? .center : .leading, spacing: 0) {
				Group {
					if isCurrent && p.karaokeEnabled && !p.line.words.isEmpty { KaraokeLyricText(line: p.line, playbackTime: p.playbackTime, isPlaying: p.isPlaying && isVisible) }
					else { Text(p.line.text) }
				}
				.font(.system(size: p.fontSize, weight: p.fontWeight)).foregroundStyle(.white).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
				.modifier(CachedLyricBlur(radius: blurR))
				.background { GeometryReader { Color.clear.preference(key: LyricHeightPreferenceKey.self, value: .init(original: [p.index: $0.size.height])) } }
				if let tr = p.line.translationText, !tr.isEmpty {
					Text(tr).font(.system(size: p.fontSize * 2 / 3, weight: .semibold)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
						.modifier(CachedLyricBlur(radius: p.showTranslation ? blurR : 0))
						.padding(.top, 8)
						.background { GeometryReader { Color.clear.preference(key: LyricHeightPreferenceKey.self, value: .init(translation: [p.index: $0.size.height])) } }
						.offset(y: p.showTranslation || reduceMotion ? 0 : -8).opacity(p.showTranslation ? 1 : 0).frame(height: p.showTranslation ? p.translationHeight : 0, alignment: .topLeading).clipped()
				}
			}.multilineTextAlignment(p.centered ? .center : .leading).frame(maxWidth: .infinity, alignment: p.centered ? .center : .leading)
		}
		.background { RoundedRectangle(cornerRadius: 10).fill(Color.gray).opacity(p.isPressed ? 0.4 : 0).padding(.horizontal, -10).padding(.vertical, -3) }
		.shadow(color: .white.opacity(isCurrent && isVisible ? 0.28 : 0), radius: isCurrent && isVisible ? 8 : 0)
		.scaleEffect(p.isPressed ? 0.9 : 1)
		.offset(y: offset)
		.opacity(isVisible ? lyricOpacity * edgeFade : 0)
		.animation(.smooth, value: p.isShowingWaitingProgress).animation(.easeOut(duration: 0.32), value: isCurrent).animation(.easeOut(duration: 0.2), value: p.isPressed)
		.onChange(of: p.layoutRevision, initial: true) { _, _ in updateOffset() }
		.onChange(of: p.currentIndex) { _, i in updateOffset(indexBecomingCurrent: i) }
		.onChange(of: p.isShowingWaitingProgress) { _, _ in updateOffset(indexBecomingCurrent: p.currentIndex) }
		.onChange(of: p.showTranslation) { _, _ in updateOffset(animatesTranslation: true) }
		.onChange(of: p.showingFullContent) { _, s in if !s { updateOffset(indexBecomingCurrent: p.currentIndex) } }
		.onDisappear { cascadeTask?.cancel() }.accessibilityHidden(true)
	}

	private var isCurrent: Bool { props.index == props.currentIndex && !props.isShowingWaitingProgress }
	private var lyricOpacity: Double { isCurrent ? 1 : (props.showingFullContent ? 0.62 : max(0.16, 0.58 - Double(abs(props.currentIndex - props.index)) * 0.09)) }
	private var lyricBlurRadius: CGFloat { props.showingFullContent || isCurrent ? 0 : min(max(CGFloat(abs(props.currentIndex - props.index)) * 0.9, 0.9), 5) }
	private var edgeFade: Double {
		guard props.pageHeight > 0 else { return 1 }
		let y = offset + props.pageOffset, zone = max(props.pageHeight * 0.08, 1)
		let top = min(max((y + props.lineHeight * 0.6) / zone, 0), 1)
		let bottom = min(max((props.pageHeight - (y + props.lineHeight * 0.4)) / zone, 0), 1)
		return Double(top * bottom)
	}
	private var isVisible: Bool { isVisible(at: offset) }
	private func isVisible(at y: CGFloat) -> Bool { -props.pageOffset < y + props.lineHeight * 2 && -props.pageOffset + props.pageHeight > y - props.lineHeight }

	private func updateOffset(indexBecomingCurrent: Int? = nil, animatesTranslation: Bool = false) {
		cascadeTask?.cancel()
		let wait: CGFloat = props.isShowingWaitingProgress ? (props.index <= props.currentIndex ? -(props.lineHeight + hydrateLyricLineSpacing) : -max(props.currentLineHeight - 40, 0)) : 0
		let target = hydrateLyricTopPadding + props.linePosition - props.currentLinePosition + wait
		if animatesTranslation && !reduceMotion && (isVisible || isVisible(at: target)) { withAnimation(lyricTranslationAnimation) { offset = target } }
		else if let cur = indexBecomingCurrent {
			guard !props.showingFullContent else { return }
			if isVisible && !reduceMotion {
				let delay = 0.1 * max(Double(props.index - cur), 0)
				cascadeTask = Task { @MainActor in
					if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
					guard !Task.isCancelled else { return }
					withAnimation(.spring) { offset = target }
				}
			} else { offset = target }
		} else { offset = target }
	}
}

private struct CachedLyricBlur: ViewModifier {
	let radius: CGFloat
	func body(content: Content) -> some View {
		if radius > 0 { content.padding(12).blur(radius: radius).drawingGroup().padding(-12) } else { content }
	}
}

private extension UIImage {
	private static let sharedCIContext = CIContext(options: [.workingColorSpace: kCFNull as Any])
	var averageColor: UIColor? {
		guard let input = CIImage(image: self), let f = CIFilter(name: "CIAreaAverage") else { return nil }
		let e = input.extent; f.setValue(input, forKey: kCIInputImageKey); f.setValue(CIVector(x: e.origin.x, y: e.origin.y, z: e.size.width, w: e.size.height), forKey: kCIInputExtentKey)
		guard let out = f.outputImage else { return nil }
		var px = [UInt8](repeating: 0, count: 4)
		Self.sharedCIContext.render(out, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
		return UIColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
	}
}

private extension UIColor {
	func adjustedHSB(saturation: CGFloat = 1, brightness: CGFloat = 1, minBrightness: CGFloat = 0, maxBrightness: CGFloat = 1) -> UIColor {
		var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
		guard getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return self }
		return UIColor(hue: h, saturation: min(max(s * saturation, 0), 1), brightness: min(max(min(max(b * brightness, 0), 1), minBrightness), maxBrightness), alpha: a)
	}
}

enum MusicDownloadService {
	private static var resolvedDownloadsPath: String { SongPlaybackCache.downloads.resolvingSymlinksInPath().standardizedFileURL.path }

	static func existingDownloadedFileURL(for song: MusicItem) -> URL? {
		if let f = existingDownloadedFileURL(from: song.down, title: song.title, artist: song.artist) { return f }
		guard let src = song.playbackURL else { return nil }
		if src.isFileURL { return existingDownloadedFileURL(from: src.absoluteString, title: song.title, artist: song.artist) }
		let raw = src.pathExtension.lowercased()
		return savedFile(title: song.title, artist: song.artist, ext: UTType(filenameExtension: raw)?.conforms(to: .audio) == true ? raw : "mp3")
	}

	static func existingDownloadedFileURL(from urlString: String, title: String, artist: String) -> URL? {
		let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, let src = URL(string: trimmed) else { return nil }
		if src.isFileURL {
			let file = src.resolvingSymlinksInPath().standardizedFileURL
			guard file.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path == resolvedDownloadsPath,
				  (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
			return file
		}
		return savedFile(title: title, artist: artist, ext: src.pathExtension.isEmpty ? "mp3" : src.pathExtension)
	}

	private static func savedFile(title: String, artist: String, ext: String) -> URL? {
		let pref = AppSettings.downloadNamingMode
		let modes = [pref] + AppSettings.DownloadNamingMode.allCases.filter { $0 != pref }
		let names = modes.map { fileName(title: title, artist: artist, extension: ext, mode: $0) } + ["\(sanitize(title))-\(sanitize(artist)).\(ext)"]
		return names.lazy.map { SongPlaybackCache.downloads.appendingPathComponent($0) }.first { FileManager.default.fileExists(atPath: $0.path) }
	}

	static func downloadSongFile(for song: MusicItem) async throws -> URL {
		if let f = existingDownloadedFileURL(for: song) { return f }
		if let src = song.playbackURL, let cached = SongPlaybackCache.localAudio(for: src) { return try await SongPlaybackCache.shared.keepDownload(file: cached, item: song) }
		let src = song.down.isEmpty ? song.playbackURL?.absoluteString ?? "" : song.down
		let mode = AppSettings.downloadNamingMode, trimmed = src.trimmingCharacters(in: .whitespacesAndNewlines)
		guard let remote = URL(string: trimmed), ["https", "http"].contains(remote.scheme?.lowercased() ?? ""), remote.host != nil else { throw URLError(.badURL) }
		let (tmp, res) = try await URLSession.shared.download(from: remote), files = FileManager.default
		defer { try? files.removeItem(at: tmp) }
		guard let http = res as? HTTPURLResponse, 200..<300 ~= http.statusCode, (try tmp.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) > 0 else { throw URLError(.badServerResponse) }
		try files.createDirectory(at: SongPlaybackCache.downloads, withIntermediateDirectories: true)
		let dest = SongPlaybackCache.downloads.appendingPathComponent(fileName(title: song.title, artist: song.artist, extension: remote.pathExtension.isEmpty ? "mp3" : remote.pathExtension, mode: mode))
		do { try files.moveItem(at: tmp, to: dest) } catch let err as CocoaError where err.code == .fileWriteFileExists { return dest }
		await SongPlaybackCache.shared.recordDownload(file: dest, item: song)
		return dest
	}

	static func fileName(title: String, artist: String, extension ext: String, mode: AppSettings.DownloadNamingMode) -> String {
		let t = sanitize(title), a = sanitize(artist)
		let name = switch mode { case .songArtist: "\(t) - \(a)"; case .artistSong: "\(a) - \(t)"; case .songOnly: t }
		return "\(name).\(ext)"
	}

	private static func sanitize(_ raw: String) -> String {
		let s = raw.components(separatedBy: CharacterSet(charactersIn: "/\\?%*|\"<>:")).joined(separator: "_").trimmingCharacters(in: .whitespacesAndNewlines)
		return s.isEmpty ? "unknown" : s
	}
}
