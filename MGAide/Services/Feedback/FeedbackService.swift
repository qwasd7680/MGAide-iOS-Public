import Foundation

protocol FeedbackServiceProtocol {
	var isConfigured: Bool { get }
	func fetchFeedback(uid: String) async throws -> [FeedbackTicket]
	func submit(_ submission: FeedbackSubmission) async throws -> FeedbackTicket
	func fetchReplies(for ticket: FeedbackTicket) async throws -> [FeedbackReply]
	func sendReply(_ reply: FeedbackReply, to ticket: FeedbackTicket) async throws -> [FeedbackReply]
	func fetchAttachment(_ remoteURL: String, for ticket: FeedbackTicket) async throws -> Data
}

struct FeedbackConfiguration {
	var baseURL: URL, authorization: String
	var isConfigured: Bool {
		baseURL.scheme?.lowercased() == "https" && baseURL.host != nil && baseURL.user == nil && baseURL.password == nil &&
		baseURL.query == nil && baseURL.fragment == nil && authorization.hasPrefix("Basic ") && authorization.count > 6 &&
		!authorization.contains("$(") && !authorization.contains("\n") && !authorization.contains("\r")
	}
}

private final class FeedbackSessionDelegate: NSObject, URLSessionTaskDelegate {
	func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

final class FeedbackService: FeedbackServiceProtocol {
	private static let dateTimeFmt = makeFormatter("yyyy-MM-dd HH:mm:ss"), dateOnlyFmt = makeFormatter("yyyy-MM-dd")
	private static func makeFormatter(_ fmt: String) -> DateFormatter { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = fmt; return f }

	private let configuration: FeedbackConfiguration, session: URLSession, delegate = FeedbackSessionDelegate(), maximumAttempts = 4
	var isConfigured: Bool { configuration.isConfigured }

	init(configuration: FeedbackConfiguration, session: URLSession? = nil) {
		self.configuration = configuration
		let config = session?.configuration ?? { let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 60; c.timeoutIntervalForResource = 300; return c }()
		config.httpCookieStorage = nil; config.httpShouldSetCookies = false; config.urlCredentialStorage = nil
		self.session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
	}
	deinit { session.invalidateAndCancel() }

	func fetchFeedback(uid: String) async throws -> [FeedbackTicket] {
		try validateUID(uid)
		let (_, bugs) = try bugList(try await readJSON(path: listPath(uid), missing: ["bugs": []]).object)
		return try bugs.compactMap { $0["uid"] as? String == uid ? try ticket(from: $0) : nil }.sorted { $0.createdAt > $1.createdAt }
	}

	func submit(_ s: FeedbackSubmission) async throws -> FeedbackTicket {
		try validate(s)
		let path = try folderPath(s.folderName, uid: s.identity.uid), indexPath = listPath(s.identity.uid)
		let first = try await readJSON(path: indexPath, missing: ["bugs": []])
		if let item = try bugList(first.object).1.first(where: { $0["folderName"] as? String == s.folderName }) { return try ticket(from: item) }
		if first.exists && !isStrongETag(first.etag) { throw FeedbackServiceError.missingETag }
		try await makeDirectory("feedback"); try await makeDirectory(path)
		let env = environmentInfo(), dateStr = Self.dateOnlyFmt.string(from: s.createdAt)
		let info = ["标题：\(s.title)", "反馈时间：\(Self.dateTimeFmt.string(from: s.createdAt))", "程序版本：\(env.version)",
					"手机型号：\(env.device)", "手机系统：\(env.os)", "状态：待解决", "日期：\(dateStr)", "分类：\(s.category)",
					"联系方式：\(s.contact)", "", "描述：", s.description, "", "媒体文件数量：\(s.attachments.count)",
					"诊断日志：\(s.diagnostics == nil ? "未附加" : "diagnostics.txt")"].joined(separator: "\n")
		try await put(Data(info.utf8), path: "\(path)/info.txt", type: "text/plain; charset=utf-8")
		var images: [String] = []
		for (i, a) in s.attachments.enumerated() {
			try Task.checkCancellation()
			let remote = "\(path)/media_\(i + 1).\(a.mimeType == "image/png" ? "png" : "jpg")"
			try await put(a.data, path: remote, type: a.mimeType); images.append(url(for: remote).absoluteString)
		}
		if let diag = s.diagnostics { try await put(Data(diag.utf8), path: "\(path)/diagnostics.txt", type: "text/plain; charset=utf-8") }

		for _ in 0..<maximumAttempts {
			try Task.checkCancellation()
			let snap = try await readJSON(path: indexPath, missing: ["bugs": []])
			var (root, bugs) = try bugList(snap.object)
			if let item = bugs.first(where: { $0["folderName"] as? String == s.folderName }) { return try ticket(from: item) }
			let maxID = bugs.compactMap { $0["id"] as? Int }.max() ?? 0
			guard maxID < Int.max else { throw FeedbackServiceError.invalidResponse }
			var item: [String: Any] = [
				"id": maxID + 1, "title": s.title, "description": s.description, "uid": s.identity.uid,
				"username": s.identity.username, "avatarUrl": s.identity.avatarURL, "category": s.category,
				"contact": s.contact, "folderName": s.folderName, "status": "待解决", "date": dateStr,
				"timestamp": Int64(s.createdAt.timeIntervalSince1970 * 1000), "images": images, "tags": [String](),
				"platform": "iOS", "appVersion": env.version, "buildDate": "", "deviceModel": env.device,
				"osVersion": env.os, "clientSubmissionId": s.id.uuidString.lowercased()
			]
			if s.diagnostics != nil { item["diagnosticsFile"] = "diagnostics.txt" }
			bugs.insert(item, at: 0); root["bugs"] = bugs
			if try await writeJSON(root, path: indexPath, replacing: snap) { return try ticket(from: item) }
		}
		throw FeedbackServiceError.conflict
	}

	func fetchReplies(for ticket: FeedbackTicket) async throws -> [FeedbackReply] {
		let path = try folderPath(ticket.folderName, uid: ticket.identity.uid)
		return try replies(from: try await readJSON(path: "\(path)/replies.json", missing: []).object)
	}

	func sendReply(_ reply: FeedbackReply, to ticket: FeedbackTicket) async throws -> [FeedbackReply] {
		guard reply.role == "user", !reply.id.isEmpty, !reply.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, reply.content.count <= 10_000 else {
			throw FeedbackServiceError.invalidInput("请输入 1–10000 字的回复。")
		}
		let path = try folderPath(ticket.folderName, uid: ticket.identity.uid) + "/replies.json"
		for _ in 0..<maximumAttempts {
			try Task.checkCancellation()
			let snap = try await readJSON(path: path, missing: [])
			guard var objects = snap.object as? [[String: Any]] else { throw FeedbackServiceError.invalidResponse }
			if objects.contains(where: { $0["clientReplyId"] as? String == reply.id }) { return try replies(from: objects) }
			objects.append(["role": "user", "content": reply.content, "timestamp": Int64(reply.timestamp.timeIntervalSince1970 * 1000), "clientReplyId": reply.id])
			if try await writeJSON(objects, path: path, replacing: snap) { return try replies(from: objects) }
		}
		throw FeedbackServiceError.conflict
	}

	func fetchAttachment(_ remoteURL: String, for ticket: FeedbackTicket) async throws -> Data {
		let path = try folderPath(ticket.folderName, uid: ticket.identity.uid)
		guard let t = URL(string: remoteURL), t.scheme == configuration.baseURL.scheme, t.host == configuration.baseURL.host,
			  t.port == configuration.baseURL.port, t.user == nil, t.password == nil, t.query == nil, t.fragment == nil,
			  t.path == url(for: "\(path)/\(t.lastPathComponent)").path,
			  t.lastPathComponent.range(of: #"^media_[0-9]+\.(jpg|jpeg|png|gif)$"#, options: .regularExpression) != nil else { throw FeedbackServiceError.unsafePath }
		let result = try await request("GET", path: "\(path)/\(t.lastPathComponent)")
		try requireSuccess(result.response); return result.data
	}

	private struct Snapshot { var object: Any, etag: String?, exists: Bool }
	private func isStrongETag(_ etag: String?) -> Bool { etag?.isEmpty == false && etag?.hasPrefix("W/") == false }

	private func readJSON(path: String, missing: Any) async throws -> Snapshot {
		let r = try await request("GET", path: path)
		if r.response.statusCode == 404 { return Snapshot(object: missing, etag: nil, exists: false) }
		try requireSuccess(r.response)
		guard let object = try? JSONSerialization.jsonObject(with: r.data) else { throw FeedbackServiceError.invalidResponse }
		return Snapshot(object: object, etag: r.response.value(forHTTPHeaderField: "ETag"), exists: true)
	}

	private func writeJSON(_ object: Any, path: String, replacing snap: Snapshot) async throws -> Bool {
		var headers = ["Content-Type": "application/json; charset=utf-8"]
		if snap.exists {
			guard isStrongETag(snap.etag), let etag = snap.etag else { throw FeedbackServiceError.missingETag }
			headers["If-Match"] = etag
		} else { headers["If-None-Match"] = "*" }
		let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .prettyPrinted])
		let r = try await request("PUT", path: path, body: data, headers: headers)
		if r.response.statusCode == 412 { return false }
		try requireSuccess(r.response); return true
	}

	private func bugList(_ object: Any) throws -> ([String: Any], [[String: Any]]) {
		guard let root = object as? [String: Any], let bugs = root["bugs"] as? [[String: Any]] else { throw FeedbackServiceError.invalidResponse }
		return (root, bugs)
	}

	private func ticket(from o: [String: Any]) throws -> FeedbackTicket {
		guard let folder = o["folderName"] as? String, let uid = o["uid"] as? String else { throw FeedbackServiceError.invalidResponse }
		_ = try folderPath(folder, uid: uid)
		let ts = (o["timestamp"] as? NSNumber)?.doubleValue ?? 0
		let date = ts > 0 ? Date(timeIntervalSince1970: ts / 1000) : ((o["date"] as? String).flatMap(Self.dateOnlyFmt.date(from:)) ?? Date(timeIntervalSince1970: 0))
		return FeedbackTicket(folderName: folder, number: o["id"] as? Int ?? 0, title: o["title"] as? String ?? "反馈",
			description: o["description"] as? String ?? "", category: o["category"] as? String ?? "未分类",
			contact: o["contact"] as? String ?? "", status: o["status"] as? String ?? "待解决", createdAt: date,
			identity: FeedbackIdentity(uid: uid, username: o["username"] as? String ?? "", avatarURL: o["avatarUrl"] as? String ?? ""),
			images: o["images"] as? [String] ?? [], appVersion: o["appVersion"] as? String ?? "",
			deviceModel: o["deviceModel"] as? String ?? "", osVersion: o["osVersion"] as? String ?? "")
	}

	private func replies(from object: Any) throws -> [FeedbackReply] {
		guard let objects = object as? [[String: Any]] else { throw FeedbackServiceError.invalidResponse }
		return try objects.enumerated().map { i, item in
			guard let content = item["content"] as? String, let role = item["role"] as? String, let ts = item["timestamp"] as? NSNumber else { throw FeedbackServiceError.invalidResponse }
			return FeedbackReply(id: item["clientReplyId"] as? String ?? "legacy_\(i)_\(ts)", role: role, content: content, timestamp: Date(timeIntervalSince1970: ts.doubleValue / 1000))
		}
	}

	private func validate(_ s: FeedbackSubmission) throws {
		try validateUID(s.identity.uid)
		guard !s.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, s.title.count <= 100 else { throw FeedbackServiceError.invalidInput("请填写 1–100 字的标题。") }
		guard !s.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, s.description.count <= 10_000 else { throw FeedbackServiceError.invalidInput("请填写 1–10000 字的问题描述。") }
		guard s.category.count <= 100, s.contact.count <= 200, s.attachments.count <= 5,
			  s.attachments.allSatisfy({ ["image/jpeg", "image/png"].contains($0.mimeType) && !$0.data.isEmpty && $0.data.count <= 10 * 1024 * 1024 }),
			  (s.diagnostics?.utf8.count ?? 0) <= 2 * 1024 * 1024 else { throw FeedbackServiceError.invalidInput("附件最多 5 张，每张不超过 10 MB；请检查反馈内容长度。") }
	}

	private func validateUID(_ uid: String) throws { guard uid.range(of: #"^([0-9]{1,20}|guest_[A-Za-z0-9-]{1,64})$"#, options: .regularExpression) != nil else { throw FeedbackServiceError.unsafePath } }
	private func folderPath(_ folder: String, uid: String) throws -> String {
		try validateUID(uid)
		guard folder.range(of: #"^feedback_[A-Za-z0-9_-]{1,180}$"#, options: .regularExpression) != nil, folder.hasSuffix("_\(uid)") else { throw FeedbackServiceError.unsafePath }
		return "feedback/\(folder)"
	}
	private func listPath(_ uid: String) -> String { "feedback/buglist_\(uid).json" }
	private func url(for path: String) -> URL { path.split(separator: "/").reduce(configuration.baseURL) { $0.appendingPathComponent(String($1)) } }

	private func request(_ method: String, path: String, body: Data? = nil, headers: [String: String] = [:]) async throws -> (data: Data, response: HTTPURLResponse) {
		guard isConfigured else { throw FeedbackServiceError.notConfigured }
		var req = URLRequest(url: url(for: path))
		req.httpMethod = method; req.httpBody = body; req.cachePolicy = .reloadIgnoringLocalCacheData; req.httpShouldHandleCookies = false
		req.setValue(configuration.authorization, forHTTPHeaderField: "Authorization"); req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
		headers.forEach { req.setValue($1, forHTTPHeaderField: $0) }
		let started = Date()
		do {
			let (data, response) = try await session.data(for: req, delegate: delegate)
			guard let http = response as? HTTPURLResponse else { throw FeedbackServiceError.invalidResponse }
			DiagnosticLogger.shared.record(.networkRequest, level: http.statusCode >= 400 && http.statusCode != 404 ? .warning : .info,
				metadata: .init(url: req.url, statusCode: http.statusCode, duration: Date().timeIntervalSince(started)))
			return (data, http)
		} catch {
			DiagnosticLogger.shared.record(.networkRequest, level: .warning, metadata: .init(url: req.url, duration: Date().timeIntervalSince(started), error: error))
			throw error
		}
	}

	private func requireSuccess(_ r: HTTPURLResponse) throws { guard (200...299).contains(r.statusCode) else { throw FeedbackServiceError.httpStatus(r.statusCode) } }
	private func makeDirectory(_ path: String) async throws { let r = try await request("MKCOL", path: path); if r.response.statusCode != 405 { try requireSuccess(r.response) } }
	private func put(_ data: Data, path: String, type: String) async throws { try requireSuccess(try await request("PUT", path: path, body: data, headers: ["Content-Type": type]).response) }
	private func environmentInfo() -> (version: String, device: String, os: String) {
		let v = AppBuildRelease.current.displayVersion, b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
		var sys = utsname(); uname(&sys)
		let machineSize = MemoryLayout.size(ofValue: sys.machine)
		let machine = withUnsafePointer(to: &sys.machine) { $0.withMemoryRebound(to: CChar.self, capacity: machineSize) { String(cString: $0) } }
		return ("\(v) (\(b))", machine, "iOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
	}
}
