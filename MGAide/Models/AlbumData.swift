import Foundation

struct AlbumAsset: Hashable { let title, url: String }
struct AlbumVideo: Identifiable, Hashable { let title, cover: String; let url: URL; var id: String { url.absoluteString } }

struct AlbumData: Identifiable, Hashable {
	let title, cover, releaseDate, description: String
	let songs: [MusicItem]; let pictures: [AlbumAsset]; let lyricBookTitle: String
	let lyricBookImages: [AlbumAsset]; let videos: [AlbumVideo]; let staff: String
	var id: String { cover + "|" + title }
	func visibleSongs(using filter: MusicBlockFilter) -> [MusicItem] { songs.filter { !$0.isBlocked(by: filter) } }
	func isVisible(using filter: MusicBlockFilter) -> Bool { songs.isEmpty || songs.contains { !$0.isBlocked(by: filter) } }
	func filteringSongs(using filter: MusicBlockFilter) -> AlbumData? {
		guard isVisible(using: filter) else { return nil }
		return AlbumData(title: title, cover: cover, releaseDate: releaseDate, description: description,
			songs: visibleSongs(using: filter), pictures: pictures, lyricBookTitle: lyricBookTitle,
			lyricBookImages: lyricBookImages, videos: videos, staff: staff)
	}

	static func decodeFeed(from data: Data) throws -> [AlbumData] {
		guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
			throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "专辑数据应为数组"))
		}
		guard !rows.isEmpty else { return [] }
		if rows[0].keys.contains("albumname") {
			var seen = Set<String>()
			return rows.compactMap { row -> AlbumData? in
				let title = str(row["albumname"]), cover = str(row["cover"]); guard !title.isEmpty, !cover.isEmpty else { return nil }
				let lb = row["lyricBook"] as? [String: Any], pic = row["picture"] as? [String: Any]
				let album = AlbumData(title: title, cover: cover, releaseDate: str(row["time"]), description: str(row["tips"]),
					songs: songs(from: row["songs"] as? [[String: Any]] ?? [], fallbackCover: cover),
					pictures: assets(from: pic?["picLink"]), lyricBookTitle: nonempty(str(lb?["title"])) ?? "歌词本",
					lyricBookImages: assets(from: lb?["images"] ?? row["lyricBook"]),
					videos: videos(from: row["video"] as? [String: Any]), staff: str(row["staff"]))
				return seen.insert(album.id).inserted ? album : nil
			}
		}
		var covers: [String] = [], groups: [String: [[String: Any]]] = [:]
		for row in rows { let c = str(row["cover"]); if groups[c] == nil { covers.append(c) }; groups[c, default: []].append(row) }
		return covers.compactMap { cover in
			guard let group = groups[cover], let first = group.first else { return nil }
			let title = str(first["title"]); guard !title.isEmpty, !cover.isEmpty else { return nil }
			let (date, desc): (String, String) = switch title {
			case "二次元凶": ("2025年9月1日", "Hanser第二个人专辑")
			case "一抹憨色": ("2022年9月15日", "Hanser第一个人专辑")
			default: (nonempty(str(first["date"])) ?? str(first["year"]), str(first["artist"]) + " 专辑")
			}
			return AlbumData(title: title, cover: cover, releaseDate: date, description: desc,
				songs: songs(from: group, fallbackCover: cover), pictures: [], lyricBookTitle: "歌词本", lyricBookImages: [], videos: [], staff: "")
		}
	}

	private static func songs(from rows: [[String: Any]], fallbackCover: String) -> [MusicItem] {
		var seen = Set<String>()
		return rows.enumerated().compactMap { i, row -> MusicItem? in
			let title = str(row["title"]); guard !title.isEmpty else { return nil }
			let src = str(row["url"]), dl = str(row["down"])
			let song = MusicItem(index: (row["index"] as? Int) ?? Int(str(row["index"])) ?? i + 1, title: title,
				cover: nonempty(str(row["cover"])) ?? fallbackCover, down: nonempty(dl) ?? src, url: nonempty(src) ?? dl,
				lyrics: str(row["lyrics"]), date: str(row["date"]), year: str(row["year"]), bvId: str(row["bvId"]),
				bvLink: str(row["bvLink"]), artist: str(row["artist"]), tag: nonempty(str(row["tag"])), neteaseLink: nonempty(str(row["wyyLink"])))
			return seen.insert(song.playbackKey).inserted ? song : nil
		}
	}

	private static func assets(from value: Any?) -> [AlbumAsset] {
		let values: [Any] = (value as? [Any]) ?? ((value as? String).map { [$0] } ?? [])
		return values.compactMap { v in
			let obj = v as? [String: Any]
			let url = obj.map { nonempty(str($0["url"])) ?? str($0["link"]) } ?? str(v)
			guard webURL(url) != nil else { return nil }
			return AlbumAsset(title: str(obj?["title"]), url: url)
		}
	}

	private static func videos(from value: [String: Any]?) -> [AlbumVideo] {
		guard let value else { return [] }
		func make(_ row: [String: Any]) -> AlbumVideo? {
			var url = webURL(str(row["link"]))
			let bvID = str(row["bvId"])
			if url == nil, !bvID.isEmpty {
				var c = URLComponents(string: "https://player.bilibili.com/player.html")!
				c.queryItems = [URLQueryItem(name: "bvid", value: bvID), URLQueryItem(name: "page", value: "1")]
				url = c.url
			}
			guard let url else { return nil }
			return AlbumVideo(title: nonempty(str(row["title"])) ?? "专辑视频", cover: str(row["videoCover"]), url: url)
		}
		var results = (value["videoList"] as? [[String: Any]] ?? []).compactMap(make)
		if results.isEmpty, let single = make(value) { results = [single] }
		var seen = Set<String>()
		return results.filter { seen.insert($0.id).inserted }
	}

	private static func str(_ raw: Any?) -> String { (raw as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
	private static func nonempty(_ s: String) -> String? { s.isEmpty ? nil : s }
	private static func webURL(_ s: String) -> URL? {
		guard let u = URL(string: s), let scheme = u.scheme?.lowercased(), ["https", "http"].contains(scheme), u.host != nil else { return nil }
		return u
	}
}
