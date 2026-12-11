import SwiftUI
import WidgetKit

struct MGAideMusicPlayerWidget: Widget {
	var body: some WidgetConfiguration {
		musicWidgetConfiguration(.player, showsLyrics: false, name: "播放器", description: "查看当前曲目，轻点打开毛怪助手播放器。", families: [.systemSmall, .systemMedium])
	}
}

struct MGAideMusicLyricsWidget: Widget {
	var body: some WidgetConfiguration {
		musicWidgetConfiguration(.lyrics, showsLyrics: true, name: "歌词", description: "查看当前曲目的歌词。刷新频率由系统决定。", families: [.systemMedium, .systemLarge])
	}
}

struct MGAideMusicShortcutsWidget: Widget {
	var body: some WidgetConfiguration {
		StaticConfiguration(kind: MusicWidgetKind.shortcuts.rawValue, provider: ShortcutsProvider()) { entry in
			HStack(spacing: 12) {
				shortcut("播放器", icon: "music.note", route: .player)
				shortcut("搜索", icon: "magnifyingglass", route: .search)
				shortcut("收藏", icon: "heart", route: .favorites)
			}.environment(\.locale, entry.locale).containerBackground(.fill.tertiary, for: .widget)
		}
		.configurationDisplayName("快捷入口").description("从主屏幕前往播放器、搜索或收藏。").supportedFamilies([.systemMedium])
	}

	private func shortcut(_ title: LocalizedStringKey, icon: String, route: MusicWidgetRoute) -> some View {
		Link(destination: route.url) {
			VStack(spacing: 8) { Image(systemName: icon).font(.title3); Text(title).font(.caption.weight(.semibold)).lineLimit(1) }
				.frame(maxWidth: .infinity, maxHeight: .infinity).background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
		}.buttonStyle(.plain)
	}
}

private func musicWidgetConfiguration(_ kind: MusicWidgetKind, showsLyrics: Bool, name: LocalizedStringKey, description: LocalizedStringKey, families: [WidgetFamily]) -> some WidgetConfiguration {
	StaticConfiguration(kind: kind.rawValue, provider: MusicWidgetProvider(showsLyrics: showsLyrics)) { entry in
		MusicWidgetContent(entry: entry, showsLyrics: showsLyrics).widgetURL(MusicWidgetRoute.player.url)
			.environment(\.locale, entry.locale).containerBackground(.fill.tertiary, for: .widget)
	}.configurationDisplayName(name).description(description).supportedFamilies(families)
}

private struct ShortcutsEntry: TimelineEntry { let date: Date; let locale: Locale }
private struct ShortcutsProvider: TimelineProvider {
	func placeholder(in context: Context) -> ShortcutsEntry { .init(date: .now, locale: musicWidgetLanguage.locale) }
	func getSnapshot(in context: Context, completion: @escaping (ShortcutsEntry) -> Void) { completion(placeholder(in: context)) }
	func getTimeline(in context: Context, completion: @escaping (Timeline<ShortcutsEntry>) -> Void) { completion(Timeline(entries: [placeholder(in: context)], policy: .never)) }
}

private struct MusicWidgetEntry: TimelineEntry {
	let date: Date; let snapshot: MusicWidgetSnapshot?; let locale: Locale
	var lyric: String? { snapshot?.lyric(at: date) }
}

private struct MusicWidgetProvider: TimelineProvider {
	let showsLyrics: Bool
	func placeholder(in context: Context) -> MusicWidgetEntry {
		let now = Date.now, lang = musicWidgetLanguage
		let snapshot = MusicWidgetSnapshot(title: lang.text("毛怪助手"), artist: "Hanser", capturedAt: now, position: 0, duration: 120, isPlaying: false,
			lyrics: [.init(position: 0, text: lang.text("歌词将显示在这里"))])
		return MusicWidgetEntry(date: now, snapshot: snapshot, locale: lang.locale)
	}
	func getSnapshot(in context: Context, completion: @escaping (MusicWidgetEntry) -> Void) {
		completion(context.isPreview ? placeholder(in: context) : .init(date: .now, snapshot: MusicWidgetSnapshot.load(), locale: musicWidgetLanguage.locale))
	}
	func getTimeline(in context: Context, completion: @escaping (Timeline<MusicWidgetEntry>) -> Void) {
		let now = Date.now, locale = musicWidgetLanguage.locale, snapshot = MusicWidgetSnapshot.load()
		let future = showsLyrics ? (snapshot?.lyricUpdateDates(after: now) ?? []) : []
		completion(Timeline(entries: ([now] + future).map { MusicWidgetEntry(date: $0, snapshot: snapshot, locale: locale) }, policy: .never))
	}
}

private struct MusicWidgetContent: View {
	let entry: MusicWidgetEntry; let showsLyrics: Bool
	var body: some View {
		VStack(alignment: .leading, spacing: 8) {
			Label { if showsLyrics { Text("歌词") } else { Text("播放器") } } icon: { Image(systemName: showsLyrics ? "quote.bubble" : "music.note") }
				.font(.caption.weight(.semibold)).foregroundStyle(.secondary)
			Spacer(minLength: 0)
			if let snapshot = entry.snapshot {
				if showsLyrics, let lyric = entry.lyric { Text(lyric).font(.title3.bold()).lineLimit(3).minimumScaleFactor(0.75) }
				Text(snapshot.title).font(showsLyrics && entry.lyric != nil ? .caption : .headline).lineLimit(2)
				Text(snapshot.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
			} else { Text("打开毛怪助手听歌").font(.headline) }
		}.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
	}
}
