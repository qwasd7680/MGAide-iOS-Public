import Foundation

struct PlaybackRecord: Codable, Identifiable, Equatable {
	var id: TimeInterval { timestamp }
	let title: String, artist: String, tag: String?, cover: String, url: String, timestamp: TimeInterval
	init(item: MusicItem, timestamp: TimeInterval = Date().timeIntervalSince1970) {
		title = item.title; artist = item.artist; tag = item.tag; cover = item.cover; url = item.playbackKey; self.timestamp = timestamp
	}
}

struct ListeningStats {
	let totalDurationSeconds: TimeInterval, totalPlayCount: Int, uniqueSongCount: Int
	let timeDistribution: [String: Int], topSongs: [(title: String, artist: String, cover: String, count: Int)]
}

enum HistoryViewMode: String, CaseIterable {
	case day = "日", week = "周", month = "月", year = "年"
	var calendarComponent: Calendar.Component {
		switch self { case .day: .day; case .week: .weekOfYear; case .month: .month; case .year: .year }
	}
	func shiftedDate(from date: Date, direction: Int, now: Date = .now, calendar: Calendar = .current) -> Date? {
		if direction > 0 && calendar.compare(date, to: now, toGranularity: calendarComponent) != .orderedAscending { return nil }
		return calendar.date(byAdding: calendarComponent, value: direction, to: date).map { min($0, now) }
	}
}

@MainActor
final class ListeningTimeService: ObservableObject {
	static let shared = ListeningTimeService()

	private struct StoredPlaybackHistory: Codable {
		let records: [PlaybackRecord]
		let dailyPlayCounts: [String: Int]
	}

	@Published private(set) var totalSeconds: TimeInterval = 0
	@Published private(set) var todaySeconds: TimeInterval = 0
	@Published private(set) var thisMonthSeconds: TimeInterval = 0
	@Published private(set) var playbackRecords: [PlaybackRecord] = []

	private let durationKey = "listening_time_history", recordsKey = "listening_playback_history", maxRecords = 5000
	private var history: [String: TimeInterval] = [:], dailyPlayCounts: [String: Int] = [:]
	private var recordsByDay: [String: [PlaybackRecord]] = [:], recordsByMonth: [String: [PlaybackRecord]] = [:]
	private var currentDayKey = "", currentMonthPrefix = "", lastRecordURL = "", lastRecordTime: TimeInterval = 0
	private var timer: Timer?, isTracking = false
	private let saveQueue = DispatchQueue(label: "com.mgaide.listening.save", qos: .utility)

	private init() { load(); recompute() }

	func startTracking() {
		guard !isTracking else { return }
		isTracking = true
		timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
			Task { @MainActor [weak self] in self?.tick() }
		}
	}

	func stopTracking() {
		guard isTracking else { return }
		isTracking = false; timer?.invalidate(); timer = nil; saveDuration()
	}

	func recordPlayback(_ item: MusicItem) {
		guard AppSettings.listeningStatsEnabled else { return }
		let now = Date().timeIntervalSince1970, elapsed = now - lastRecordTime
		if item.playbackKey == lastRecordURL && elapsed >= 0 && elapsed < 1.5 { return }
		lastRecordURL = item.playbackKey; lastRecordTime = now
		let record = PlaybackRecord(item: item, timestamp: now)
		let day = Self.dateKey(Date(timeIntervalSince1970: now))
		dailyPlayCounts[day, default: 0] += 1
		playbackRecords.insert(record, at: 0)
		if playbackRecords.count > maxRecords {
			playbackRecords.removeLast(playbackRecords.count - maxRecords)
			rebuildIndexes()
		} else {
			recordsByDay[day, default: []].insert(record, at: 0)
			recordsByMonth[String(day.prefix(7)), default: []].insert(record, at: 0)
		}
		saveRecords()
	}

	func stats(for mode: HistoryViewMode, date: Date = Date()) -> ListeningStats {
		let filtered = filterRecords(for: mode, date: date)
		let grouped = Dictionary(grouping: filtered, by: \.url).values.sorted {
			$0.count != $1.count ? $0.count > $1.count : $0[0].timestamp > $1[0].timestamp
		}
		var dist = ["凌晨": 0, "上午": 0, "下午": 0, "晚上": 0]
		let cal = Calendar.current
		for r in filtered {
			let h = cal.component(.hour, from: Date(timeIntervalSince1970: r.timestamp))
			dist[h < 6 ? "凌晨" : h < 12 ? "上午" : h < 18 ? "下午" : "晚上", default: 0] += 1
		}
		return ListeningStats(
			totalDurationSeconds: durationForRange(mode: mode, date: date),
			totalPlayCount: playCounts(for: mode, date: date).values.reduce(0, +),
			uniqueSongCount: grouped.count, timeDistribution: dist,
			topSongs: grouped.prefix(mode == .year ? 10 : 3).map { ($0[0].title, $0[0].artist, $0[0].cover, $0.count) }
		)
	}

	func dailyTimeline(for date: Date = Date()) -> [PlaybackRecord] { recordsByDay[Self.dateKey(date)] ?? [] }
	func lastPlayedCover(for date: Date, mode: HistoryViewMode = .day) -> String? { filterRecords(for: mode, date: date).first?.cover }

	nonisolated static var isoWeekCalendar: Calendar {
		var cal = Calendar(identifier: .iso8601)
		cal.timeZone = TimeZone.autoupdatingCurrent
		return cal
	}

	func weeklyDurations(for date: Date = Date()) -> [(day: Date, hours: Double)] {
		let cal = Self.isoWeekCalendar
		guard let start = cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)) else { return [] }
		return (0..<7).compactMap { i in
			guard let day = cal.date(byAdding: .day, value: i, to: start) else { return nil }
			return (day, (history[Self.dateKey(day)] ?? 0) / 3600.0)
		}
	}

	func monthlyDurations(for date: Date = Date()) -> [String: TimeInterval] {
		let prefix = Self.monthPrefix(date)
		return history.filter { $0.key.hasPrefix(prefix) && $0.value > 0 }
	}

	func monthPlayCounts(for date: Date = Date()) -> [String: Int] { playCounts(for: .month, date: date) }

	private func playCounts(for mode: HistoryViewMode, date: Date) -> [String: Int] {
		let cal = mode == .week ? Self.isoWeekCalendar : Calendar.current
		guard let range = cal.dateInterval(of: mode.calendarComponent, for: date) else { return [:] }
		let firstDay = Self.dateKey(range.start), nextDay = Self.dateKey(range.end)
		return dailyPlayCounts.filter { firstDay <= $0.key && $0.key < nextDay }
	}

	private func tick() {
		guard isTracking, AppSettings.listeningStatsEnabled else { return }
		let key = Self.todayKey(), next = (history[key] ?? 0) + 1
		history[key] = next
		if key != currentDayKey { recompute() }
		else { todaySeconds += 1; totalSeconds += 1; thisMonthSeconds += 1 }
		if Int(next) % 30 == 0 { saveDuration() }
	}

	private func recompute() {
		let now = Date()
		currentDayKey = Self.dateKey(now); currentMonthPrefix = Self.monthPrefix(now)
		todaySeconds = history[currentDayKey] ?? 0; totalSeconds = history.values.reduce(0, +)
		thisMonthSeconds = history.reduce(0) { $1.key.hasPrefix(currentMonthPrefix) ? $0 + $1.value : $0 }
	}

	private func filterRecords(for mode: HistoryViewMode, date: Date) -> [PlaybackRecord] {
		switch mode {
		case .day: return recordsByDay[Self.dateKey(date)] ?? []
		case .month: return recordsByMonth[Self.monthPrefix(date)] ?? []
		case .week:
			let cal = Self.isoWeekCalendar
			return playbackRecords.filter { cal.isDate(Date(timeIntervalSince1970: $0.timestamp), equalTo: date, toGranularity: .weekOfYear) }
		case .year:
			let cal = Calendar.current
			return playbackRecords.filter { cal.isDate(Date(timeIntervalSince1970: $0.timestamp), equalTo: date, toGranularity: .year) }
		}
	}

	private func durationForRange(mode: HistoryViewMode, date: Date) -> TimeInterval {
		switch mode {
		case .day: return history[Self.dateKey(date)] ?? 0
		case .week:
			let cal = Self.isoWeekCalendar
			guard let start = cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)) else { return 0 }
			return (0..<7).reduce(0) { sum, i in sum + (cal.date(byAdding: .day, value: i, to: start).flatMap { history[Self.dateKey($0)] } ?? 0) }
		case .month: let p = Self.monthPrefix(date); return history.reduce(0) { $1.key.hasPrefix(p) ? $0 + $1.value : $0 }
		case .year: let y = String(Self.dateKey(date).prefix(4)); return history.reduce(0) { $1.key.hasPrefix(y) ? $0 + $1.value : $0 }
		}
	}

	// MARK: - Formatting
	private nonisolated static let fmtLock = NSLock()
	private nonisolated(unsafe) static var durationFormatters: [String: DateComponentsFormatter] = [:]

	func formattedTotal(locale: Locale) -> String { Self.formatDuration(totalSeconds, locale: locale) }
	func formattedToday() -> String { Self.formatCompact(todaySeconds) }
	func formattedThisMonth() -> String { Self.formatCompact(thisMonthSeconds) }

	nonisolated static func formatDuration(_ seconds: TimeInterval, locale: Locale) -> String {
		let safe = (seconds.isFinite && seconds >= 0) ? seconds : 0
		let totalMins = Int(safe) / 60, h = totalMins / 60, m = totalMins % 60
		let id = locale.identifier
		// Zero-allocation fast path matching Foundation DateComponentsFormatter(.abbreviated) for app's 4 locales
		if id.hasPrefix("zh") || id.hasPrefix("yue") {
			if h == 0 { return "\(m)分钟" }
			return m == 0 ? "\(h)小时" : "\(h)小时\(m)分钟"
		} else if id.hasPrefix("ja") {
			if h == 0 { return "\(m)分" }
			return m == 0 ? "\(h)時間" : "\(h)時間\(m)分"
		} else if id.hasPrefix("en") {
			if h == 0 { return "\(m)m" }
			return m == 0 ? "\(h)h" : "\(h)h \(m)m"
		}
		fmtLock.lock(); defer { fmtLock.unlock() }
		let f: DateComponentsFormatter
		if let cached = durationFormatters[id] { f = cached } else {
			var cal = Calendar(identifier: .gregorian); cal.locale = locale
			let created = DateComponentsFormatter()
			created.calendar = cal; created.allowedUnits = [.hour, .minute]; created.unitsStyle = .abbreviated
			durationFormatters[id] = created; f = created
		}
		return f.string(from: safe) ?? "0m"
	}

	nonisolated static func formatCompact(_ seconds: TimeInterval) -> String {
		guard seconds.isFinite, seconds >= 0 else { return "0min" }
		let hours = seconds / 3600
		if hours >= 10 { return "\(Int(hours))h" }
		if hours >= 1 { let r = (hours * 10).rounded() / 10; return r == r.rounded() ? "\(Int(r))h" : "\(r)h" }
		return "\(max(0, Int((seconds / 60).rounded())))min"
	}

	nonisolated static func formatMMSS(_ seconds: Double) -> String {
		guard seconds.isFinite, seconds >= 0 else { return "00:00" }
		let v = Int(seconds); return String(format: "%02d:%02d", v / 60, v % 60)
	}

	// MARK: - Persistence
	private func saveDuration() { UserDefaults.standard.set(history, forKey: durationKey) }

	private func saveRecords() {
		let snapshot = StoredPlaybackHistory(records: playbackRecords, dailyPlayCounts: dailyPlayCounts)
		let key = recordsKey
		saveQueue.async {
			if let data = try? JSONEncoder().encode(snapshot) { UserDefaults.standard.set(data, forKey: key) }
		}
	}

	private func load() {
		history = UserDefaults.standard.dictionary(forKey: durationKey) as? [String: TimeInterval] ?? [:]
		if let data = UserDefaults.standard.data(forKey: recordsKey) {
			let decoder = JSONDecoder()
			if let snapshot = try? decoder.decode(StoredPlaybackHistory.self, from: data) {
				playbackRecords = snapshot.records; dailyPlayCounts = snapshot.dailyPlayCounts
			} else if let records = try? decoder.decode([PlaybackRecord].self, from: data) {
				playbackRecords = records
				for r in records { dailyPlayCounts[Self.dateKey(Date(timeIntervalSince1970: r.timestamp)), default: 0] += 1 }
			}
		}
		rebuildIndexes()
	}

	private func rebuildIndexes() {
		var byDay: [String: [PlaybackRecord]] = [:], byMonth: [String: [PlaybackRecord]] = [:]
		for r in playbackRecords {
			let dKey = Self.dateKey(Date(timeIntervalSince1970: r.timestamp))
			byDay[dKey, default: []].append(r); byMonth[String(dKey.prefix(7)), default: []].append(r)
		}
		recordsByDay = byDay; recordsByMonth = byMonth
	}

	// Howard Hinnant Gregorian ASCII civil-from-days + day-number string cache (zero DateFormatter, calendar-invariant, live TZ)
	private nonisolated static let dayCacheLock = NSLock()
	private nonisolated(unsafe) static var cachedDayKeys: [Int: String] = [:]

	@inline(__always)
	nonisolated static func dateKey(_ date: Date, timeZone: TimeZone = .autoupdatingCurrent) -> String {
		let localSecs = Int(floor(date.timeIntervalSince1970)) + timeZone.secondsFromGMT(for: date)
		let dayNum = localSecs >= 0 ? (localSecs / 86_400) : ((localSecs - 86_399) / 86_400)
		dayCacheLock.lock()
		if let hit = cachedDayKeys[dayNum] { dayCacheLock.unlock(); return hit }
		dayCacheLock.unlock()

		let z = dayNum + 719_468, era = (z >= 0 ? z : z - 146_096) / 146_097, doe = z - era * 146_097
		let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365
		let doy = doe - (365 * yoe + yoe / 4 - yoe / 100), mp = (5 * doy + 2) / 153
		let m = mp < 10 ? mp + 3 : mp - 9, y = yoe + era * 400 + (m <= 2 ? 1 : 0), d = doy - (153 * mp + 2) / 5 + 1
		let result = withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 10) { buf -> String in
			buf[0] = UInt8(48 + (y / 1000) % 10); buf[1] = UInt8(48 + (y / 100) % 10); buf[2] = UInt8(48 + (y / 10) % 10)
			buf[3] = UInt8(48 + y % 10); buf[4] = 45; buf[5] = UInt8(48 + m / 10); buf[6] = UInt8(48 + m % 10)
			buf[7] = 45; buf[8] = UInt8(48 + d / 10); buf[9] = UInt8(48 + d % 10)
			return String(decoding: buf, as: UTF8.self)
		}
		dayCacheLock.lock()
		if cachedDayKeys.count > 2048 { cachedDayKeys.removeAll(keepingCapacity: true) }
		cachedDayKeys[dayNum] = result; dayCacheLock.unlock()
		return result
	}

	nonisolated static func todayKey() -> String { dateKey(Date()) }
	nonisolated static func monthPrefix(_ date: Date = Date()) -> String { String(dateKey(date).prefix(7)) }
}
