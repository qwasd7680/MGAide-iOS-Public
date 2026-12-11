import SwiftUI
import SDWebImageSwiftUI

struct TrackArtwork: View {
	let cover: String
	var body: some View { Color(uiColor: .tertiarySystemFill).overlay { Image(systemName: "music.note").foregroundStyle(.secondary); WebImage(url: URL(string: cover)).resizable().scaledToFill() }.clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous)).accessibilityHidden(true) }
}

struct LyricSpotlight: View {
	let items: [MusicItem]; var libraryRevision: Int = 0; let onPlay: (MusicItem, Double) -> Void
	@State private var song: MusicItem?; @State private var excerpt: [LRCLine] = []
	var body: some View {
		ZStack(alignment: .leading) {
			if let song = song ?? items.first(where: { $0.playbackURL != nil }) {
				VStack(alignment: .leading, spacing: 16) {
					Label("歌词选段", systemImage: "quote.opening").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
					if excerpt.isEmpty { Button { onPlay(song, 0) } label: { Text(song.title).font(.title.bold()) } }
					else { VStack(alignment: .leading, spacing: 4) { ForEach(excerpt) { l in Button { onPlay(song, l.timeInSeconds) } label: { Text(l.text).font(.title3.bold()).frame(maxWidth: .infinity, alignment: .leading) }.accessibilityHint("从这一句开始播放") } } }
					Button { onPlay(song, excerpt.first?.timeInSeconds ?? 0) } label: {
						HStack(spacing: 10) {
							TrackArtwork(cover: song.cover).frame(width: 40, height: 40)
							VStack(alignment: .leading, spacing: 2) { Text(song.title).font(.subheadline.bold()).lineLimit(1); Text(song.artist).font(.caption).foregroundStyle(.white.opacity(0.88)).lineLimit(1) }
							Spacer(); Image(systemName: "play.circle.fill").font(.title)
						}.contentShape(Rectangle())
					}.accessibilityIdentifier("home.lyric.play")
				}.frame(maxWidth: .infinity, alignment: .leading).padding(20).foregroundStyle(.white).buttonStyle(.plain).background {
					ZStack {
						Color(red: 0.20, green: 0.19, blue: 0.40)
						GeometryReader { g in WebImage(url: URL(string: song.cover)).resizable().scaledToFill().frame(width: g.size.width, height: g.size.height).blur(radius: 12) }
						LinearGradient(colors: [.black.opacity(0.70), .black.opacity(0.50)], startPoint: .leading, endPoint: .trailing)
					}
				}.clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
			}
		}.onChange(of: libraryRevision, initial: true) { _, _ in
			if let song, items.contains(where: { $0.playbackKey == song.playbackKey }) { return }
			excerpt = []; song = items.filter { $0.playbackURL != nil && !$0.lyrics.isEmpty }.randomElement() ?? items.first(where: { $0.playbackURL != nil })
		}.task(id: song?.playbackKey) {
			guard let song, !song.lyrics.isEmpty, let lines = try? await LyricsService.shared.fetchLyrics(from: song.lyrics), !Task.isCancelled, !lines.isEmpty else { return }
			excerpt = Self.pickExcerpt(from: lines)
		}
	}
	private static let creditPrefixes = ["作词", "词：", "词:", "作曲", "曲：", "曲:", "演唱", "编曲", "原唱", "翻唱", "和声", "混音", "母带", "制作人", "录音", "出品", "监制", "策划", "统筹", "企划", "音乐制作", "配唱", "词曲", "曲绘", "lyricist", "lyrics by", "composed by", "composer:", "arranged by", "mastering", "mixed by", "vocal:"]
	static func pickExcerpt(from lines: [LRCLine]) -> [LRCLine] {
		let ok = lines.map { let t = $0.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(); return !t.isEmpty && !creditPrefixes.contains(where: t.hasPrefix) }
		if let s = lines.indices.dropLast().filter({ ok[$0] && ok[$0 + 1] }).randomElement() { return [lines[s], lines[s + 1]] }
		return lines.indices.first(where: { ok[$0] }).map { [lines[$0]] } ?? []
	}
}

struct RecentMusicSection: View {
	let music, live, slices: [MusicItem]; var libraryRevision: Int = 0; let isLoading: Bool; let onPlay: (MusicItem, [MusicItem]) -> Void
	@AppStorage("audio.recent.includeLive") private var includeLive = false; @AppStorage("audio.recent.includeSlices") private var includeSlices = false
	@State private var recent: [MusicItem] = []
	private struct RefreshKey: Equatable { let rev: Int; let live, slices: Bool }
	static func newest(_ items: [MusicItem]) -> [MusicItem] {
		var top: [(item: MusicItem, date: Int, idx: Int)] = []; top.reserveCapacity(13)
		func better(_ a: (item: MusicItem, date: Int, idx: Int), _ b: (item: MusicItem, date: Int, idx: Int)) -> Bool {
			if a.date != b.date { return a.date > b.date }
			let c = a.item.title.trimmingCharacters(in: .whitespacesAndNewlines).localizedStandardCompare(b.item.title.trimmingCharacters(in: .whitespacesAndNewlines))
			return c != .orderedSame ? c == .orderedAscending : a.idx < b.idx
		}
		for (idx, item) in items.enumerated() {
			let d = MusicItemSortTool.dateKey(item); if top.count == 12, d < top[11].date { continue }; let e = (item, d, idx)
			if let dup = top.firstIndex(where: { $0.item.playbackKey == item.playbackKey }) { guard better(e, top[dup]) else { continue }; top.remove(at: dup) }
			else if top.count == 12, !better(e, top[11]) { continue }
			top.insert(e, at: top.firstIndex { better(e, $0) } ?? top.count); if top.count > 12 { top.removeLast() }
		}
		return top.map(\.item)
	}
	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			HStack {
				Text("近期上新").font(.title2.bold()).accessibilityAddTraits(.isHeader); Spacer()
				Menu { Section("上新来源") { Label("常规曲库", systemImage: "checkmark"); Toggle("线下 Live", isOn: $includeLive); Toggle("直播切片", isOn: $includeSlices) } } label: { Image(systemName: "line.3.horizontal.decrease.circle").font(.title3).frame(minWidth: 44, minHeight: 44) }.accessibilityLabel("上新来源")
			}
			if recent.isEmpty {
				if isLoading { ProgressView("正在加载…").frame(maxWidth: .infinity).padding(.vertical) } else { Text("暂无可显示的歌曲").font(.subheadline).foregroundStyle(.secondary) }
			} else {
				ScrollView(.horizontal) {
					LazyHStack(alignment: .top, spacing: 12) {
						ForEach(recent, id: \.playbackKey) { song in
							Button { onPlay(song, recent) } label: {
								VStack(alignment: .leading, spacing: 6) { TrackArtwork(cover: song.cover).frame(width: 154, height: 154); Text(song.title).font(.headline).lineLimit(2); Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1) }.frame(width: 154, alignment: .leading)
							}.buttonStyle(.plain)
						}
					}.scrollTargetLayout()
				}.scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
			}
		}.onChange(of: RefreshKey(rev: libraryRevision, live: includeLive, slices: includeSlices), initial: true) { _, _ in recent = Self.newest(music + (includeLive ? live : []) + (includeSlices ? slices : [])) }
	}
}

struct RandomPicks: View {
	let items: [MusicItem]; var libraryRevision: Int = 0; let onPlay: (MusicItem, [MusicItem]) -> Void; @State private var picks: [MusicItem] = []
	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack { Text("随机推荐").font(.title2.bold()).accessibilityAddTraits(.isHeader); Spacer(); Button("换一批", systemImage: "arrow.clockwise", action: refresh).font(.subheadline) }
			VStack(spacing: 0) { ForEach(picks, id: \.playbackKey) { item in MusicItemView(album: item) { onPlay(item, picks) }; if item.playbackKey != picks.last?.playbackKey { Divider().padding(.leading, 76) } } }.background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
		}.onChange(of: libraryRevision, initial: true) { _, _ in refresh() }
	}
	private func refresh() {
		let prev = Set(picks.map(\.playbackKey)); var next = MusicItemSortTool.randomPick(items.filter { !prev.contains($0.playbackKey) }, count: 3)
		if next.count < 3 { next += MusicItemSortTool.randomPick(items.filter { prev.contains($0.playbackKey) }, count: 3 - next.count) }
		picks = next
	}
}
