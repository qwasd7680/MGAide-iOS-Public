import CommonCrypto
import Foundation
import Security

private extension String { var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) } }

enum TrackCommentSource: Hashable, Identifiable {
	case bilibili(String), netease(UInt64)
	var id: Self { self }
	var title: String { switch self { case .bilibili(""): ""; case .bilibili: "哔哩哔哩"; case .netease: "网易云音乐" } }
	var publicURL: URL {
		switch self {
		case .bilibili(let id): URL(string: "https://www.bilibili.com/video/\(id)") ?? URL(string: "https://www.bilibili.com")!
		case .netease(let id): URL(string: "https://music.163.com/song?id=\(id)")!
		}
	}
	private static func isValidBiliID(_ raw: String) -> Bool {
		let u = raw.utf8
		if u.count == 12, raw.hasPrefix("BV") { return u.dropFirst(2).allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) } }
		return raw.hasPrefix("av") && (UInt64(raw.dropFirst(2)) ?? 0) > 0
	}
	static func sources(for song: MusicItem) -> [Self] {
		var sources: [Self] = []; let videoID = song.bvId.trimmed
		if isValidBiliID(videoID) { sources.append(.bilibili(videoID)) }
		else if !song.bvLink.isEmpty, let link = URLComponents(string: song.bvLink.trimmed) {
			let last = link.path.split(separator: "/").last.map { String($0).trimmed } ?? "", q = link.queryItems?.first { $0.name == "bvid" }?.value?.trimmed ?? ""
			if isValidBiliID(last) { sources.append(.bilibili(last)) } else if isValidBiliID(q) { sources.append(.bilibili(q)) }
		}
		if let text = song.neteaseLink, let id = neteaseID(from: text) { sources.append(.netease(id)) }
		return sources
	}
	private static func neteaseID(from text: String) -> UInt64? {
		let value = text.trimmed; if let id = UInt64(value), id > 0 { return id }
		guard value.contains("163.com") else { return nil }
		if let s = value.range(of: "://") {
			let after = value[s.upperBound...], end = after.firstIndex { $0 == "/" || $0 == "?" || $0 == "#" || $0 == ":" } ?? after.endIndex, host = after[..<end].lowercased()
			guard host == "163.com" || host.hasSuffix(".163.com") else { return nil }
			if let songR = after[end...].range(of: "/song"), let idR = after[songR.upperBound...].range(of: "id=") {
				var id: UInt64 = 0, digits = 0
				for b in after[idR.upperBound...].utf8 { if b >= 48 && b <= 57 { id = id &* 10 &+ UInt64(b - 48); digits += 1; if digits > 19 { break } } else { break } }
				if digits > 0, digits <= 19, id > 0 { return id }
			}
		}
		guard let url = URLComponents(string: value), let host = url.host?.lowercased(), host == "163.com" || host.hasSuffix(".163.com") else { return nil }
		func extract(_ page: URLComponents) -> UInt64? {
			let path = page.path.split(separator: "/"); guard let i = path.firstIndex(of: "song") else { return nil }
			if let q = page.queryItems?.first(where: { $0.name == "id" })?.value.flatMap(UInt64.init), q > 0 { return q }
			if let p = path.dropFirst(i + 1).first.flatMap({ UInt64($0) }), p > 0 { return p }
			return nil
		}
		return url.fragment.flatMap(URLComponents.init(string:)).flatMap(extract) ?? extract(url)
	}
}

struct TrackComment: Identifiable { let id, author, text: String; let likes: Int; let date: Date? }
struct TrackCommentPage { let items: [TrackComment]; let nextOffset: Int? }
protocol TrackCommentsServiceProtocol { func page(for source: TrackCommentSource, offset: Int) async throws -> TrackCommentPage }

final class TrackCommentsService: TrackCommentsServiceProtocol {
	private let session: URLSession, pageSize = 20, aidLock = NSLock(); private var aidCache: [String: UInt64] = [:]
	private static let defaultSession: URLSession = { let c = URLSessionConfiguration.ephemeral; c.httpShouldSetCookies = false; c.timeoutIntervalForRequest = 12; return URLSession(configuration: c) }()
	init(session: URLSession? = nil) { self.session = session ?? Self.defaultSession }

	func page(for source: TrackCommentSource, offset: Int) async throws -> TrackCommentPage {
		let safe = max(0, offset)
		switch source { case .bilibili(let id): return try await bilibiliPage(videoID: id, offset: safe); case .netease(let id): return try await neteasePage(songID: id, offset: safe) }
	}

	private func bilibiliPage(videoID: String, offset: Int) async throws -> TrackCommentPage {
		let reference = "https://www.bilibili.com/video/\(videoID)", aid: UInt64
		if videoID.hasPrefix("av"), let numericID = UInt64(videoID.dropFirst(2)), numericID > 0 { aid = numericID }
		else if let cached = aidLock.withLock({ aidCache[videoID] }) { aid = cached }
		else {
			guard let lookupURL = URL(string: "https://api.bilibili.com/x/web-interface/view?bvid=\(videoID)") else { throw URLError(.badURL) }
			let root = try await fetch(URLRequest(url: lookupURL), referer: reference)
			guard number(root["code"]) == 0, let meta = root["data"] as? [String: Any], let video = number(meta["aid"]), video > 0 else { throw URLError(.cannotParseResponse) }
			aid = UInt64(video); aidLock.withLock { aidCache[videoID] = aid }
		}
		let root = try await fetch(URLRequest(url: URL(string: "https://api.bilibili.com/x/v2/reply?type=1&oid=\(aid)&pn=\(offset / pageSize + 1)&ps=\(pageSize)&sort=2")!), referer: reference)
		guard number(root["code"]) == 0, let data = root["data"] as? [String: Any] else { throw URLError(.cannotParseResponse) }
		let rows = data["replies"] as? [[String: Any]] ?? []
		let items = collect(rows) { i, row in
			comment(id: row["rpid_str"] ?? row["rpid"], fallbackID: "\(offset)-\(i)", author: (row["member"] as? [String: Any])?["uname"], text: (row["content"] as? [String: Any])?["message"], likes: row["like"], timestamp: row["ctime"])
		}
		let next = offset + pageSize, total = number((data["page"] as? [String: Any])?["count"])
		return TrackCommentPage(items: items, nextOffset: (rows.count >= pageSize && (total.map { next < $0 } ?? true)) ? next : nil)
	}

	private func neteasePage(songID: UInt64, offset: Int) async throws -> TrackCommentPage {
		let payload = try JSONSerialization.data(withJSONObject: ["rid": songID, "limit": pageSize, "offset": offset, "beforeTime": 0])
		var req = URLRequest(url: URL(string: "https://music.163.com/weapi/v1/resource/comments/R_SO_4_\(songID)")!)
		req.httpMethod = "POST"; req.httpBody = try NeteaseCommentRequest.form(for: payload)
		req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type"); req.setValue("https://music.163.com", forHTTPHeaderField: "Origin"); req.setValue("os=pc; appver=3.1.17", forHTTPHeaderField: "Cookie")
		let root = try await fetch(req, referer: "https://music.163.com/")
		guard number(root["code"]) == 200 else { throw URLError(.cannotParseResponse) }
		let nested = root["data"] as? [String: Any], rows = (root["comments"] as? [[String: Any]]) ?? (nested?["comments"] as? [[String: Any]]) ?? []
		let items = collect(rows) { i, row in
			comment(id: row["commentId"], fallbackID: "\(offset)-\(i)", author: (row["user"] as? [String: Any])?["nickname"], text: row["content"], likes: row["likedCount"], timestamp: row["time"], timestampDivisor: 1_000)
		}
		let next = offset + rows.count, total = number(root["total"] ?? nested?["total"]) ?? 0, more = (root["more"] ?? root["hasMore"] ?? nested?["more"] ?? nested?["hasMore"]) as? Bool
		return TrackCommentPage(items: items, nextOffset: !rows.isEmpty && (more ?? (next < total)) ? next : nil)
	}

	private func collect(_ rows: [[String: Any]], _ build: (Int, [String: Any]) -> TrackComment?) -> [TrackComment] {
		var seen = Set<String>(); return rows.enumerated().compactMap { i, row in guard let item = build(i, row), seen.insert(item.id).inserted else { return nil }; return item }
	}
	private func fetch(_ request: URLRequest, referer: String) async throws -> [String: Any] {
		var req = request; req.setValue(referer, forHTTPHeaderField: "Referer"); req.setValue("application/json", forHTTPHeaderField: "Accept")
		let (data, res) = try await session.data(for: req)
		guard let http = res as? HTTPURLResponse, (200..<300).contains(http.statusCode), let body = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw URLError(.badServerResponse) }
		return body
	}
	private func number(_ value: Any?) -> Int? { if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return Int(exactly: n) }; return (value as? String).flatMap(Int.init) }
	private func comment(id: Any?, fallbackID: String, author: Any?, text: Any?, likes: Any?, timestamp: Any?, timestampDivisor: Double = 1) -> TrackComment? {
		guard let msg = text as? String, !msg.trimmed.isEmpty else { return nil }
		let rawID: String? = (id as? String).flatMap { let t = $0.trimmed; return t.isEmpty ? nil : t } ?? (id as? NSNumber).flatMap { CFGetTypeID($0) != CFBooleanGetTypeID() ? $0.stringValue : nil }
		let date = number(timestamp).flatMap { $0 > 0 ? Date(timeIntervalSince1970: Double($0) / timestampDivisor) : nil }
		return TrackComment(id: rawID ?? fallbackID, author: author as? String ?? "", text: msg, likes: max(0, number(likes) ?? 0), date: date)
	}
}

private enum NeteaseCommentRequest {
	private enum FormError: Error { case encryptionFailed }
	private static let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".utf8), baseKey = Data("0CoJUm6Qyw8W8jud".utf8), iv = Data("0102030405060708".utf8)
	private static let queryAllowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
	private static let rsaKey: SecKey? = {
		guard let data = Data(base64Encoded: "MIGJAoGBAOC1CfYlnfhkLbw1ZikBR33yJnfsFStf9orOYVu3tyUVKzqxeodq6opap20uQXYp7E7jQfVhNfzPaVKAEE4DEuy9qSVXyThwEUr2ydBcT38MNoW3pGvuJVkyV1zOELQk2BPP5IddPoIEe5fd71J0HVRrjiidxpNbPs4EYtsKIrjnAgMBAAE=") else { return nil }
		return SecKeyCreateWithData(data as CFData, [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary, nil)
	}()
	static func form(for payload: Data) throws -> Data {
		let sessionKey = Data((0..<16).map { _ in alphabet[Int.random(in: alphabet.indices)] })
		let params = try encrypt(try encrypt(payload, key: baseKey).base64EncodedData(), key: sessionKey).base64EncodedString()
		guard let key = rsaKey else { throw FormError.encryptionFailed }
		let padded = Data(repeating: 0, count: SecKeyGetBlockSize(key) - sessionKey.count) + Data(sessionKey.reversed())
		guard let enc = SecKeyCreateEncryptedData(key, .rsaEncryptionRaw, padded as CFData, nil) as Data?, let encoded = params.addingPercentEncoding(withAllowedCharacters: queryAllowed) else { throw FormError.encryptionFailed }
		return Data("params=\(encoded)&encSecKey=\(enc.map { String(format: "%02x", $0) }.joined())".utf8)
	}
	private static func encrypt(_ input: Data, key: Data) throws -> Data {
		let cap = input.count + kCCBlockSizeAES128; var out = Data(count: cap), written = 0
		let status = out.withUnsafeMutableBytes { dst in input.withUnsafeBytes { src in key.withUnsafeBytes { kb in iv.withUnsafeBytes { ivb in
			CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding), kb.baseAddress, key.count, ivb.baseAddress, src.baseAddress, input.count, dst.baseAddress, cap, &written)
		}}}}
		guard status == kCCSuccess else { throw FormError.encryptionFailed }; return out.prefix(written)
	}
}
