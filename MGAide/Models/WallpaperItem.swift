import Foundation

struct WallpaperItem: Identifiable, Decodable, Hashable {
	let pid, title, author, tag, type, source, sourcelink, previewLink, link: String
	let links: [String]; let date, id: String; let tags: [String]
	private let categoryMask: UInt8
	private static let tagDelimiters = CharacterSet(charactersIn: ",，")

	enum CodingKeys: String, CodingKey {
		case pid, title, author, tag, type, source, sourcelink, link, date
		case previewLink = "preview_link"
	}

	init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		func str(_ k: CodingKeys) throws -> String { try c.decodeIfPresent(String.self, forKey: k) ?? "" }
		pid = try str(.pid); title = try str(.title); author = try str(.author)
		tag = try str(.tag); type = try str(.type); source = try str(.source)
		sourcelink = try str(.sourcelink); previewLink = try str(.previewLink); date = try str(.date)
		if let values = try? c.decode([String].self, forKey: .link) {
			links = values.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
		} else {
			let value = try str(.link); links = value.isEmpty ? [] : [value]
		}
		link = links.first ?? ""; id = "\(pid)|\(previewLink)|\(link)"

		var parsed = tag.components(separatedBy: Self.tagDelimiters)
			.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
		let normType = type.trimmingCharacters(in: .whitespacesAndNewlines)
		if !normType.isEmpty, !parsed.contains(normType) { parsed.append(normType) }
		tags = parsed

		let set = Set(parsed)
		var mask: UInt8 = 0
		if set.contains("动态壁纸") || set.contains("动态") || link.lowercased().hasSuffix(".mp4") { mask |= 1 << 0 }
		if set.contains("漫画") { mask |= 1 << 1 }
		if set.contains("表情包") { mask |= 1 << 2 }
		if set.contains("竖屏精选") || set.contains("竖屏") || title.contains("竖屏") { mask |= 1 << 3 }
		if set.contains("横屏精选") || set.contains("横屏") || title.contains("横屏") { mask |= 1 << 4 }
		if set.contains("手表精选") || set.contains("手表") || title.contains("手表") { mask |= 1 << 5 }
		categoryMask = mask
	}

	var isLive: Bool { (categoryMask & (1 << 0)) != 0 }
	var isComic: Bool { (categoryMask & (1 << 1)) != 0 }
	var isEmoji: Bool { (categoryMask & (1 << 2)) != 0 }
	var isPortrait: Bool { (categoryMask & (1 << 3)) != 0 }
	var isLandscape: Bool { (categoryMask & (1 << 4)) != 0 }
	var isWatch: Bool { (categoryMask & (1 << 5)) != 0 }
	var displayImageURL: URL? { URL(string: previewLink.isEmpty ? link : previewLink) }
	var viewerURLs: [URL] {
		(isComic && !links.isEmpty ? links : !link.isEmpty ? [link] : !previewLink.isEmpty ? [previewLink] : []).compactMap(URL.init(string:))
	}
	var sourceURL: URL? {
		URL(string: sourcelink.trimmingCharacters(in: CharacterSet(charactersIn: "`")).trimmingCharacters(in: .whitespacesAndNewlines))
	}
}
