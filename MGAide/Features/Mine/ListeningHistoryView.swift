import SwiftUI
import SDWebImageSwiftUI

struct ListeningHistoryView: View {
	@ObservedObject private var service = ListeningTimeService.shared; @ObservedObject private var blockSettings = AppSettings.audioBlocking
	@State private var mode: HistoryViewMode = .day; @State private var currentDate = Date()
	@Environment(\.dismiss) private var dismiss; @Environment(\.locale) private var locale
	private static let hhmmFormatter: DateFormatter = { let df = DateFormatter(); df.dateFormat = "HH:mm"; return df }()
	private let periodBuckets: [(String, Color)] = [("凌晨", Color(red: 0.62, green: 0.66, blue: 0.85)), ("上午", Color(red: 1.0, green: 0.80, blue: 0.50)), ("下午", Color(red: 0.51, green: 0.83, blue: 0.98)), ("晚上", Color(red: 0.70, green: 0.62, blue: 0.86))]

	var body: some View {
		NavigationStack {
			GeometryReader { geo in
				let isWide = geo.size.width > 700, inset: CGFloat = isWide ? 48 : 16
				ScrollView {
					VStack(spacing: isWide ? 20 : 16) {
						Picker("模式", selection: $mode) { ForEach(HistoryViewMode.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) } }.pickerStyle(.segmented).padding(.horizontal, inset)
						HStack {
							Button { shift(-1) } label: { Image(systemName: "chevron.left").font(.system(size: 14, weight: .semibold)) }; Spacer()
							dateLabel.font(.subheadline.weight(.semibold)); Spacer()
							Button { shift(1) } label: { Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)) }.disabled(mode.shiftedDate(from: currentDate, direction: 1) == nil)
						}.padding(.vertical, 8).padding(.horizontal, 12).background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, inset)
						modeContent(stats: service.stats(for: mode, date: currentDate), inset: inset)
					}.padding(.vertical, 12).readableContent(maxWidth: 900)
				}
			}.themedPageBackground().navigationTitle("听歌记录").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
		}
	}
	private var dateLabel: Text {
		let month = currentDate.formatted(.dateTime.year().month().locale(locale))
		return switch mode {
		case .day: Text(currentDate, format: .dateTime.year().month().day().locale(locale))
		case .week: Text("\(month) · 第 \(ListeningTimeService.isoWeekCalendar.component(.weekOfYear, from: currentDate)) 周")
		case .month: Text(verbatim: month)
		case .year: Text(currentDate, format: .dateTime.year().locale(locale))
		}
	}
	private func shift(_ dir: Int) { if let d = mode.shiftedDate(from: currentDate, direction: dir) { currentDate = d } }

	@ViewBuilder private func modeContent(stats: ListeningStats, inset: CGFloat) -> some View {
		if mode == .day {
			let timeline = service.dailyTimeline(for: currentDate).filter { !blockSettings.filter.excludes(title: $0.title, artist: $0.artist, tag: $0.tag) }
			if timeline.isEmpty && stats.totalPlayCount == 0 { ContentUnavailableView("今日暂无听歌记录", systemImage: "music.note.list").padding(.vertical, 40) }
			else {
				if let top = stats.topSongs.first {
					HStack(spacing: 12) {
						coverThumb(top.cover, size: 56, corner: 8, placeholderIcon: "music.note")
						VStack(alignment: .leading, spacing: 4) { Text("今日听得最多").font(.caption).foregroundColor(.secondary); songLabels(top.title, top.artist, titleFont: .subheadline.weight(.semibold), spacing: 4) }
						Spacer(); Text("\(top.count)次").font(.subheadline.weight(.medium)).foregroundColor(.accentColor)
					}.historyCard(padding: 14, inset: inset)
				}
				statsCard(stats, inset: inset)
				if !timeline.isEmpty {
					VStack(alignment: .leading, spacing: 12) {
						Text("今日听歌时间线").font(.headline)
						ForEach(timeline) { r in
							HStack(spacing: 12) {
								Text(Self.hhmmFormatter.string(from: Date(timeIntervalSince1970: r.timestamp))).font(.system(size: 13, design: .monospaced)).foregroundColor(.secondary).frame(width: 44, alignment: .leading)
								if !r.cover.isEmpty, let url = URL(string: r.cover) { WebImage(url: url).resizable().scaledToFill().frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 6)) }
								songLabels(r.title, r.artist, titleFont: .subheadline)
							}
						}
					}.historyCard(inset: inset)
				}
			}
		} else {
			switch mode {
			case .week: weeklyChartCard(service.weeklyDurations(for: currentDate), inset: inset)
			case .month: calendarHeatMap(playCounts: service.monthPlayCounts(for: currentDate), inset: inset)
			case .year: yearlyGrid(inset: inset)
			case .day: EmptyView()
			}
			if !stats.topSongs.isEmpty { topSongsCard(mode == .week ? "本周单曲" : (mode == .month ? "本月单曲" : "本年单曲"), songs: stats.topSongs, inset: inset) }
			statsCard(stats, inset: inset)
		}
	}
	private func statsCard(_ stats: ListeningStats, inset: CGFloat) -> some View {
		let total = stats.timeDistribution.values.reduce(0, +)
		return VStack(spacing: 12) {
			HStack(spacing: 0) {
				statItem("总时长", Text(verbatim: ListeningTimeService.formatDuration(stats.totalDurationSeconds, locale: locale))); Spacer()
				statItem("听歌次数", Text("\(stats.totalPlayCount) 次")); Spacer()
				statItem("不同歌曲", Text("\(stats.uniqueSongCount) 首"))
			}
			Divider()
			if total > 0 {
				VStack(spacing: 8) {
					GeometryReader { geo in
						HStack(spacing: 2) { ForEach(periodBuckets, id: \.0) { p, c in let n = stats.timeDistribution[p] ?? 0; if n > 0 { RoundedRectangle(cornerRadius: 4).fill(c).frame(width: max(0, geo.size.width * CGFloat(n) / CGFloat(total) - 1)) } } }
					}.frame(height: 20).clipShape(RoundedRectangle(cornerRadius: 10))
					HStack(spacing: 0) {
						ForEach(periodBuckets, id: \.0) { p, c in let n = stats.timeDistribution[p] ?? 0; if n > 0 { HStack(spacing: 4) { Circle().fill(c).frame(width: 8, height: 8); Text("\(p) \(Int(Double(n) / Double(total) * 100))%").font(.caption2).foregroundColor(.secondary) }.frame(maxWidth: .infinity) } }
					}
				}
			} else { Text("暂无数据").font(.caption).foregroundColor(.secondary).frame(maxWidth: .infinity).padding(.vertical, 8) }
		}.historyCard(inset: inset)
	}
	private func statItem(_ label: LocalizedStringKey, _ value: Text) -> some View { VStack(spacing: 4) { value.font(.system(size: 20, weight: .bold, design: .rounded)); Text(label).font(.caption).foregroundColor(.secondary) }.frame(maxWidth: .infinity) }
	private func topSongsCard(_ title: LocalizedStringKey, songs: [(title: String, artist: String, cover: String, count: Int)], inset: CGFloat) -> some View {
		VStack(alignment: .leading, spacing: 12) {
			Text(title).font(.headline)
			ForEach(songs.indices, id: \.self) { i in
				let s = songs[i]
				HStack(spacing: 12) {
					Text("\(i + 1)").font(.system(size: 16, weight: .bold, design: .rounded)).foregroundColor(i < 3 ? .accentColor : .secondary).frame(width: 24)
					coverThumb(s.cover, size: 44, corner: 6); songLabels(s.title, s.artist, titleFont: .subheadline.weight(.medium)); Spacer()
					Text("\(s.count)次").font(.subheadline).foregroundColor(.accentColor)
				}
			}
		}.historyCard(inset: inset)
	}
	private func weeklyChartCard(_ durations: [(day: Date, hours: Double)], inset: CGFloat) -> some View {
		let maxHours = durations.map(\.hours).max() ?? 1
		return VStack(alignment: .leading, spacing: 12) {
			Text("一周听歌时长").font(.headline)
			HStack(alignment: .bottom, spacing: 0) {
				ForEach(durations, id: \.day) { item in
					VStack(spacing: 4) {
						if item.hours > 0 { Text(String(format: "%.1f", item.hours)).font(.system(size: 9)).foregroundColor(.secondary) }
						RoundedRectangle(cornerRadius: 4).fill(item.hours > 0 ? Color.accentColor : Color(.systemGray5)).frame(height: maxHours > 0 ? max(4, CGFloat(item.hours / maxHours) * 120) : 4)
						Text(item.day, format: .dateTime.weekday(.narrow).locale(locale)).font(.caption2).foregroundColor(.secondary)
					}.frame(maxWidth: .infinity)
				}
			}.frame(height: 150, alignment: .bottom)
		}.historyCard(inset: inset)
	}
	private func calendarHeatMap(playCounts: [String: Int], inset: CGFloat) -> some View {
		let cal = Calendar.current, comps = cal.dateComponents([.year, .month], from: currentDate), year = comps.year ?? 2026, month = comps.month ?? 1
		let dayCount = cal.range(of: .day, in: .month, for: currentDate)?.count ?? 30, offset = cal.component(.weekday, from: cal.date(from: comps) ?? currentDate) - 1
		return VStack(alignment: .leading, spacing: 12) {
			Text("\(month)月听歌日历").font(.headline)
			HStack(spacing: 0) { ForEach(["日", "一", "二", "三", "四", "五", "六"], id: \.self) { Text($0).font(.caption2).foregroundColor(.secondary).frame(maxWidth: .infinity) } }
			LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
				ForEach(0..<(offset + dayCount), id: \.self) { i in
					if i < offset { Color.clear.frame(height: 44) }
					else if let cellDate = cal.date(from: DateComponents(year: year, month: month, day: i - offset + 1)) {
						let day = i - offset + 1, key = String(format: "%04d-%02d-%02d", year, month, day), isToday = cal.isDateInToday(cellDate)
						Group {
							if (playCounts[key] ?? 0) > 0, let cover = service.lastPlayedCover(for: cellDate) { WebImage(url: URL(string: cover)).resizable().scaledToFill().frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 6)) }
							else { RoundedRectangle(cornerRadius: 6).fill(isToday ? Color.accentColor.opacity(0.15) : Color(.systemGray6)).frame(width: 40, height: 40).overlay { Text("\(day)").font(.caption).foregroundColor(isToday ? .accentColor : .primary) } }
						}.frame(height: 44)
					}
				}
			}
		}.historyCard(inset: inset)
	}
	private func yearlyGrid(inset: CGFloat) -> some View {
		let year = Calendar.current.component(.year, from: currentDate)
		return VStack(alignment: .leading, spacing: 12) {
			Text("\(year)年听歌足迹").font(.headline)
			LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
				ForEach(1...12, id: \.self) { month in
					let label = "\(month)月"
					if let d = Calendar.current.date(from: DateComponents(year: year, month: month, day: 1)), let cover = service.lastPlayedCover(for: d, mode: .month), !cover.isEmpty, let url = URL(string: cover) {
						WebImage(url: url).resizable().scaledToFill().frame(width: 60, height: 60).clipShape(RoundedRectangle(cornerRadius: 8))
							.overlay(alignment: .bottom) { Text(label).font(.caption2.weight(.semibold)).foregroundColor(.white).padding(.vertical, 2).padding(.horizontal, 6).background(Color.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 4)).padding(4) }
					} else { RoundedRectangle(cornerRadius: 8).fill(Color(.systemGray6)).frame(width: 60, height: 60).overlay { Text(label).font(.caption2).foregroundColor(.secondary) } }
				}
			}
		}.historyCard(inset: inset)
	}
	private func songLabels(_ title: String, _ artist: String, titleFont: Font, spacing: CGFloat = 2) -> some View {
		VStack(alignment: .leading, spacing: spacing) { Text(title).font(titleFont).lineLimit(1).marquee(); Text(artist).font(.caption).foregroundColor(.secondary).lineLimit(1).marquee() }
	}
	@ViewBuilder private func coverThumb(_ cover: String, size: CGFloat, corner: CGFloat, placeholderIcon: String? = nil) -> some View {
		if !cover.isEmpty, let url = URL(string: cover) { WebImage(url: url).resizable().scaledToFill().frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: corner)) }
		else { RoundedRectangle(cornerRadius: corner).fill(Color(.systemGray5)).frame(width: size, height: size).overlay { if let placeholderIcon { Image(systemName: placeholderIcon).foregroundColor(.secondary) } } }
	}
}
private extension View { func historyCard(padding: CGFloat = 16, inset: CGFloat) -> some View { self.padding(padding).background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12)).padding(.horizontal, inset) } }
