import Foundation

enum HanserDynamicSource: String, CaseIterable, Identifiable, Sendable {
	case bilibili, club
	var id: Self { self }
	var name: String { self == .bilibili ? "哔哩哔哩" : "毛怪俱乐部" }
	var profileURL: URL {
		self == .bilibili ? URL(string: "https://space.bilibili.com/11073/dynamic")! : URL(string: "https://2550505.com/space/1")!
	}
	fileprivate var requestURL: URL {
		self == .bilibili
			? URL(string: "https://api.bilibili.com/x/polymer/web-dynamic/v1/feed/space?host_mid=11073&features=itemOpusStyle,listOnlyfans,opusBigCover,onlyfansVote")!
			: URL(string: "https://2550505.com/post/user/list?uid=1&page=1")!
	}
}

struct HanserDynamicPost: Identifiable, Hashable, Sendable {
	let source: HanserDynamicSource, postID, title, body, quotedBody, author: String
	let avatar: URL?, date: Date?, images: [URL], likes: Int?, replies: Int?
	var id: String { source.rawValue + "." + postID }
	var originalURL: URL {
		(source == .bilibili ? URL(string: "https://t.bilibili.com/")! : URL(string: "https://2550505.com/post/")!).appendingPathComponent(postID)
	}
}

protocol HanserDynamicServiceProtocol: Sendable {
	func posts(from source: HanserDynamicSource) async throws -> [HanserDynamicPost]
}

struct HanserDynamicService: HanserDynamicServiceProtocol {
	private let session: URLSession
	init(session: URLSession = .shared) { self.session = session }

	private nonisolated(unsafe) static let clubFmtLock = NSLock()
	private nonisolated(unsafe) static let clubFormatter: DateFormatter = {
		let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
		f.timeZone = TimeZone(identifier: "Asia/Shanghai"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f
	}()

	func posts(from source: HanserDynamicSource) async throws -> [HanserDynamicPost] {
		var req = URLRequest(url: source.requestURL, timeoutInterval: 15)
		req.setValue("application/json", forHTTPHeaderField: "Accept")
		req.setValue("MGAide/iOS", forHTTPHeaderField: "User-Agent")
		req.setValue(source.profileURL.absoluteString, forHTTPHeaderField: "Referer")
		let (data, res) = try await session.data(for: req)
		guard let http = res as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
		return try Self.decode(data, from: source)
	}

	private typealias Fields = [String: Any]

	static func decode(_ data: Data, from source: HanserDynamicSource) throws -> [HanserDynamicPost] {
		guard let env = try JSONSerialization.jsonObject(with: data) as? Fields, integer(env["code"]) == 0 else { throw URLError(.badServerResponse) }
		let rawRows = source == .bilibili ? (env["data"] as? Fields)?["items"] : env["list"]
		guard let rows = rawRows as? [Any] else { throw URLError(.cannotParseResponse) }
		var seen = Set<String>()
		return rows.compactMap { row in
			guard let fields = row as? Fields else { return nil }
			let post = source == .bilibili ? biliPost(fields) : clubPost(fields)
			guard let post, seen.insert(post.id).inserted else { return nil }
			return post
		}
	}

	private static func clubPost(_ f: Fields) -> HanserDynamicPost? {
		guard let postID = identifier(f["id"]) else { return nil }
		let author = f["author"] as? Fields
		let orig = compactImages(f["primaryPictures"] as? [Any] ?? [])
		let dateStr = text(f["post_time"])
		let parsedDate: Date? = dateStr.isEmpty ? nil : { clubFmtLock.lock(); defer { clubFmtLock.unlock() }; return clubFormatter.date(from: dateStr) }()
		return HanserDynamicPost(source: .club, postID: postID, title: text(f["title"]), body: text(f["content"]), quotedBody: "",
			author: nonempty(author?["nickname"]) ?? "Hanser", avatar: imageURL(author?["avatar"]), date: parsedDate,
			images: orig.isEmpty ? compactImages(f["pictures"] as? [Any] ?? []) : orig,
			likes: integer(f["likes"]), replies: integer(f["replies"]))
	}

	private static func biliPost(_ f: Fields) -> HanserDynamicPost? {
		guard let postID = identifier(f["id_str"]) ?? identifier(f["id"]), let modules = f["modules"] as? Fields else { return nil }
		let author = modules["module_author"] as? Fields, stats = modules["module_stat"] as? Fields
		let content = biliContent(modules), quoted = ((f["orig"] as? Fields)?["modules"] as? Fields).map(biliContent)
		return HanserDynamicPost(source: .bilibili, postID: postID, title: content.title, body: content.body,
			quotedBody: [quoted?.title, quoted?.body].compactMap { nonempty($0) }.joined(separator: "\n"),
			author: nonempty(author?["name"]) ?? "Hanser", avatar: imageURL(author?["face"]),
			date: integer(author?["pub_ts"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: Double($0)) : nil },
			images: content.images.isEmpty ? quoted?.images ?? [] : content.images,
			likes: integer((stats?["like"] as? Fields)?["count"]), replies: integer((stats?["comment"] as? Fields)?["count"]))
	}

	private static func biliContent(_ m: Fields) -> (title: String, body: String, images: [URL]) {
		let dyn = m["module_dynamic"] as? Fields, major = dyn?["major"] as? Fields
		let opus = major?["opus"] as? Fields, archive = major?["archive"] as? Fields, article = major?["article"] as? Fields, draw = major?["draw"] as? Fields
		let title = nonempty(opus?["title"]) ?? nonempty((opus?["title"] as? Fields)?["text"]) ?? nonempty(archive?["title"]) ?? text(article?["title"])
		let body = nonempty((dyn?["desc"] as? Fields)?["text"]) ?? nonempty((opus?["summary"] as? Fields)?["text"]) ?? nonempty(archive?["desc"]) ?? text(article?["desc"])
		var images: [Any] = (opus?["pics"] as? [Any] ?? []).compactMap { ($0 as? Fields)?["url"] }
		images += (draw?["items"] as? [Any] ?? []).compactMap { ($0 as? Fields)?["src"] }
		if let cover = archive?["cover"] { images.append(cover) }
		images += article?["covers"] as? [Any] ?? []
		return (title, body, compactImages(images))
	}

	private static func compactImages(_ values: [Any]) -> [URL] {
		var seen = Set<URL>()
		return values.compactMap(imageURL).filter { seen.insert($0).inserted }
	}

	private static func imageURL(_ value: Any?) -> URL? {
		guard var raw = nonempty(value) else { return nil }
		if raw.hasPrefix("//") { raw = "https:" + raw }
		guard var c = URLComponents(string: raw), let scheme = c.scheme?.lowercased(), ["https", "http"].contains(scheme),
			  c.host?.isEmpty == false, c.user == nil, c.password == nil else { return nil }
		if scheme == "http" && c.port == 80 { c.port = nil }
		c.scheme = "https"
		return c.url
	}

	private static func identifier(_ value: Any?) -> String? {
		if let s = value as? String, let id = UInt64(s), id > 0 { return String(id) }
		if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), let id = UInt64(exactly: n), id > 0 { return String(id) }
		return nil
	}

	private static func integer(_ value: Any?) -> Int? {
		if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return Int(exactly: n) }
		return (value as? String).flatMap(Int.init)
	}

	private static func text(_ value: Any?) -> String { (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
	private static func nonempty(_ value: Any?) -> String? { let r = text(value); return r.isEmpty ? nil : r }
}
