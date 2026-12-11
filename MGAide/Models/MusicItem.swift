import Foundation
import SwiftData

struct MusicItem: Identifiable, Codable, Hashable {
	var id = UUID()
	let index: Int
	let title, cover, down, url, lyrics, date, year, bvId, bvLink, artist: String
	let tag: String?
	var neteaseLink: String? = nil

	enum CodingKeys: String, CodingKey {
		case title, artist, url, cover, date, bvId, bvLink, year, tag, lyrics, index, down
		case neteaseLink = "wyyLink"
	}

	var playbackURL: URL? {
		let raw = url.trimmingCharacters(in: .whitespacesAndNewlines)
		if !raw.isEmpty, let u = URL(string: raw) { return u }
		let dl = down.trimmingCharacters(in: .whitespacesAndNewlines)
		return dl.isEmpty ? nil : URL(string: dl)
	}
	var playbackKey: String {
		let raw = url.trimmingCharacters(in: .whitespacesAndNewlines)
		if !raw.isEmpty { return raw }
		let dl = down.trimmingCharacters(in: .whitespacesAndNewlines)
		return dl.isEmpty ? "\(title)|\(artist)|\(index)" : dl
	}
	var favoriteKey: String { playbackKey }
	func isBlocked(by filter: MusicBlockFilter) -> Bool { filter.excludes(title: title, artist: artist, tag: tag) }
}

extension MusicItem {
	init(from decoder: Decoder) throws {
		let f = try decoder.container(keyedBy: CodingKeys.self)
		func text(_ key: CodingKeys) -> String {
			if let s = try? f.decode(String.self, forKey: key) { return s }
			return (try? f.decode(Int.self, forKey: key)).map(String.init) ?? ""
		}
		title = try f.decode(String.self, forKey: .title)
		index = Int(text(.index)) ?? 0
		cover = text(.cover); url = text(.url)
		let dl = text(.down); down = dl.isEmpty ? url : dl
		artist = text(.artist); lyrics = text(.lyrics); date = text(.date); year = text(.year)
		bvId = text(.bvId); bvLink = text(.bvLink)
		tag = try f.decodeIfPresent(String.self, forKey: .tag)
		neteaseLink = try f.decodeIfPresent(String.self, forKey: .neteaseLink)
	}
}

@Model
final class FavoriteMusicEntity {
	@Attribute(.unique) var musicKey: String
	var index: Int
	var title: String
	var cover: String
	var down: String
	var url: String
	var lyrics: String
	var date: String
	var year: String
	var bvId: String
	var bvLink: String
	var artist: String
	var tag: String?
	var neteaseLink: String?
	var createdAt: Date

	init(item: MusicItem, createdAt: Date = .now) {
		musicKey = item.favoriteKey; index = item.index; title = item.title; cover = item.cover
		down = item.down; url = item.url; lyrics = item.lyrics; date = item.date; year = item.year
		bvId = item.bvId; bvLink = item.bvLink; artist = item.artist; tag = item.tag
		neteaseLink = item.neteaseLink; self.createdAt = createdAt
	}

	var musicItem: MusicItem {
		MusicItem(index: index, title: title, cover: cover, down: down, url: url, lyrics: lyrics,
				  date: date, year: year, bvId: bvId, bvLink: bvLink, artist: artist, tag: tag, neteaseLink: neteaseLink)
	}
}

extension Array where Element == MusicItem {
	func excludingBlocked(by blockFilter: MusicBlockFilter) -> [MusicItem] { filter { !$0.isBlocked(by: blockFilter) } }
	func mergingVisibleOrder(_ visible: [MusicItem]) -> [MusicItem] {
		let ids = Set(visible.map(\.id))
		var it = visible.makeIterator()
		return map { ids.contains($0.id) ? (it.next() ?? $0) : $0 }
	}
}

enum MusicItemSortTool {
	static func randomPick15(_ items: [MusicItem]) -> [MusicItem] { randomPick(items, count: 15) }
	static func randomPick(_ items: [MusicItem], count: Int) -> [MusicItem] {
		guard count > 0, !items.isEmpty else { return [] }
		let k = min(count, items.count)
		if k == items.count { return items.shuffled() }
		// Partial Fisher-Yates: O(k) when k << n instead of shuffling all N items
		var pool = items
		for i in 0..<k { let j = Int.random(in: i..<pool.count); if i != j { pool.swapAt(i, j) } }
		return Array(pool.prefix(k))
	}
	static func sortByYearAndDateNewestFirst(_ items: [MusicItem]) -> [MusicItem] { sortByIntKey(items, key: dateKey, descending: true) }
	static func sortByYearAndDateOldestFirst(_ items: [MusicItem]) -> [MusicItem] { sortByIntKey(items, key: dateKey, descending: false) }
	static func sortByIndexDescending(_ items: [MusicItem]) -> [MusicItem] { sortByIntKey(items, key: \.index, descending: true) }
	static func sortByIndexAscending(_ items: [MusicItem]) -> [MusicItem] { sortByIntKey(items, key: \.index, descending: false) }
	static func sortByTitleAZ(_ items: [MusicItem]) -> [MusicItem] { sortByTitle(items, descending: false) }
	static func sortByTitleZA(_ items: [MusicItem]) -> [MusicItem] { sortByTitle(items, descending: true) }

	@inline(__always)
	static func dateKey(_ item: MusicItem) -> Int {
		let parts = item.date.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: { "./-".contains($0) })
		let hasYear = parts.first?.count == 4
		let md = hasYear ? parts.dropFirst() : parts[...]
		let y = (hasYear ? parts.first.flatMap { Int($0) } : nil) ?? Int(item.year.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
		let m = md.first.flatMap { Int($0) } ?? 0
		let d = md.dropFirst().first.flatMap { Int($0) } ?? 0
		return y * 10000 + m * 100 + d
	}

	private static func sortByIntKey(_ items: [MusicItem], key: (MusicItem) -> Int, descending: Bool) -> [MusicItem] {
		let n = items.count; guard n > 1 else { return items }
		var entries = ContiguousArray<(k: Int, idx: Int)>(); entries.reserveCapacity(n)
		for i in 0..<n { entries.append((key(items[i]), i)) }
		entries.sort { a, b in a.k != b.k ? (descending ? a.k > b.k : a.k < b.k) : a.idx < b.idx }
		var i = 0
		while i < n {
			var j = i + 1; while j < n && entries[j].k == entries[i].k { j += 1 }
			if j - i > 1 {
				var ties: [(tk: String, idx: Int)] = []; ties.reserveCapacity(j - i)
				for p in i..<j { let idx = entries[p].idx; ties.append((normalizeTitle(items[idx].title), idx)) }
				ties.sort { a, b in a.tk != b.tk ? a.tk < b.tk : a.idx < b.idx }
				for p in 0..<(j - i) { entries[i + p] = (entries[i].k, ties[p].idx) }
			}
			i = j
		}
		var out: [MusicItem] = []; out.reserveCapacity(n)
		for e in entries { out.append(items[e.idx]) }
		return out
	}

	private static func sortByTitle(_ items: [MusicItem], descending: Bool) -> [MusicItem] {
		guard items.count > 1 else { return items }
		var entries: [(tk: String, index: Int, idx: Int)] = []; entries.reserveCapacity(items.count)
		for i in items.indices { entries.append((normalizeTitle(items[i].title), items[i].index, i)) }
		entries.sort { a, b in
			if a.tk != b.tk { return descending ? a.tk > b.tk : a.tk < b.tk }
			return a.index != b.index ? (descending ? a.index > b.index : a.index < b.index) : a.idx < b.idx
		}
		return entries.map { items[$0.idx] }
	}

	private static func normalizeTitle(_ value: String) -> String {
		value.trimmingCharacters(in: .whitespacesAndNewlines)
			.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased()
	}
}
