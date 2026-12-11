import Foundation

private let utcGregorian: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(secondsFromGMT: 0)!; return c }()

struct MemorialDayDate: Hashable, Sendable {
	let year: Int?; let month, day: Int
	init?(year: Int? = nil, month: Int, day: Int) {
		guard (1...12).contains(month), (1...31).contains(day), year.map({ (1...9999).contains($0) }) ?? true else { return nil }
		let comps = DateComponents(year: year ?? 2000, month: month, day: day)
		guard let date = utcGregorian.date(from: comps), utcGregorian.dateComponents([.year, .month, .day], from: date) == comps else { return nil }
		self.year = year; self.month = month; self.day = day
	}
	static func parse(_ value: String) -> Self? {
		let parts = value.split(separator: ".", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
		let nums = parts.compactMap(Int.init)
		guard nums.count == parts.count else { return nil }
		return nums.count == 2 ? Self(month: nums[0], day: nums[1]) : nums.count == 3 ? Self(year: nums[0], month: nums[1], day: nums[2]) : nil
	}
	var label: String { year.map { "\($0)年\(month)月\(day)日" } ?? "每年\(month)月\(day)日" }
	fileprivate var identity: String { "\(year.map(String.init) ?? "annual").\(month).\(day)" }
}

struct MemorialDayEntry: Identifiable, Hashable, Sendable {
	let index: Int; let title, content: String; let dates: [MemorialDayDate]
	var id: String { "\(index)|\(title)|\(dates.map(\.identity).joined(separator: ","))" }
	var dateLabel: String { dates.map(\.label).joined(separator: "、") }
	var isHanserBirthday: Bool { title == "Hanser·生日" }
}

struct MemorialDayOccurrence: Identifiable, Equatable, Sendable {
	let entry: MemorialDayEntry; let nextDate: Date; let previousDate: Date?; let daysUntilNext: Int; let totalDays: Int?
	var id: String { entry.id }; var isToday: Bool { daysUntilNext == 0 }; var countdownLabel: String { isToday ? "今天" : "\(daysUntilNext)天" }
	var distanceLabel: String {
		let next = isToday ? "距下次 今天" : "距下次 \(daysUntilNext)天"
		guard let totalDays else { return next }
		return totalDays < 0 ? "距首次 \(-totalDays)天 · \(next)" : "已过去 \(totalDays)天 · \(next)"
	}
}

struct MemorialDayCalculator {
	private var calendar: Calendar
	init(timeZone: TimeZone = .current) { var c = Calendar(identifier: .gregorian); c.timeZone = timeZone; self.calendar = c }

	func occurrence(of entry: MemorialDayEntry, on now: Date) -> MemorialDayOccurrence? {
		let today = calendar.startOfDay(for: now)
		guard let year = calendar.dateComponents([.year], from: today).year else { return nil }
		var nextDate: Date?, previousDate: Date?, firstDate: Date?
		for item in entry.dates {
			let origin = item.year.flatMap { date(for: item, in: $0) }
			if let origin { firstDate = min(firstDate ?? origin, origin); if origin > today { nextDate = min(nextDate ?? origin, origin); continue } }
			for y in (year - 1)...(year + 1) {
				if let originYear = item.year, y < originYear { continue }
				guard let d = date(for: item, in: y) else { continue }
				if d >= today { nextDate = min(nextDate ?? d, d) }; if d <= today { previousDate = max(previousDate ?? d, d) }
			}
		}
		guard let nextDate, let remaining = civilDayDelta(from: today, to: nextDate) else { return nil }
		return MemorialDayOccurrence(entry: entry, nextDate: nextDate, previousDate: previousDate,
			daysUntilNext: remaining, totalDays: firstDate.flatMap { civilDayDelta(from: $0, to: today) })
	}

	func sortedOccurrences(for entries: [MemorialDayEntry], on today: Date) -> [MemorialDayOccurrence] {
		entries.compactMap { occurrence(of: $0, on: today) }.sorted {
			$0.nextDate != $1.nextDate ? $0.nextDate < $1.nextDate : $0.entry.index != $1.entry.index ? $0.entry.index < $1.entry.index : $0.id < $1.id
		}
	}

	private func civilDayDelta(from start: Date, to end: Date) -> Int? {
		guard let s = utcGregorian.date(from: calendar.dateComponents([.year, .month, .day], from: start)),
			  let e = utcGregorian.date(from: calendar.dateComponents([.year, .month, .day], from: end)) else { return nil }
		return utcGregorian.dateComponents([.day], from: s, to: e).day
	}

	private func date(for item: MemorialDayDate, in year: Int) -> Date? {
		guard let ms = calendar.date(from: DateComponents(year: year, month: item.month, day: 1)),
			  let days = calendar.range(of: .day, in: .month, for: ms) else { return nil }
		return calendar.date(from: DateComponents(year: year, month: item.month, day: min(item.day, days.count)))
	}
}
