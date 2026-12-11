import Foundation
import SwiftData

enum AccountAPIError: LocalizedError, Equatable {
	case rejected(code: Int, message: String?)
	case invalidResponse
	case serviceUnavailable

	var errorDescription: String? {
		switch self {
		case .rejected(let code, let message):
			if let msg = message?.trimmingCharacters(in: .whitespacesAndNewlines), !msg.isEmpty { return msg }
			return code == 401 ? String(localized: "登录状态无效或已过期，请重新登录") : String(localized: "服务器未能完成登录，请稍后重试")
		case .invalidResponse: return String(localized: "服务器返回的账号资料不完整，请稍后重试")
		case .serviceUnavailable: return String(localized: "账号服务暂时不可用，请稍后重试")
		}
	}
}

private struct AccountResponse: Decodable {
	let code: Int?
	let msg: String?
	let message: String?
	var bestMessage: String? {
		for m in [msg, message] {
			if let t = m?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
		}
		return nil
	}
}

private struct UserInfoEnvelope: Decodable {
	let code: Int
	let msg: String?
	let message: String?
	let info: UserInfo?
	var bestMessage: String? {
		for m in [msg, message] {
			if let t = m?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
		}
		return nil
	}
}

struct APIClient: APIClientProtocol {
	private let session: URLSession
	private let contentEndpoints: () throws -> ContentEndpoints
	private static let decoder = JSONDecoder()
	private static let formAllowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
	static let shared = APIClient()

	init(session: URLSession = .shared, contentEndpoints: @escaping () throws -> ContentEndpoints = ContentEndpoints.requireCurrent) {
		self.session = session
		self.contentEndpoints = contentEndpoints
		CookiePersistence.restoreCookies()
	}

	private func requestData(_ resource: ContentEndpoints.Resource, using endpoints: ContentEndpoints) async throws -> Data {
		var req = endpoints.request(for: resource, cachePolicy: .reloadIgnoringLocalCacheData)
		req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
		req.setValue("no-cache", forHTTPHeaderField: "Pragma")
		let (data, res) = try await performRequest(req)
		guard (200...299).contains(res.statusCode) else { throw URLError(.badServerResponse) }
		return data
	}

	private func performRequest(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
		let start = ProcessInfo.processInfo.systemUptime
		do {
			let (data, res) = try await session.data(for: request)
			guard let http = res as? HTTPURLResponse else { throw URLError(.badServerResponse) }
			DiagnosticLogger.shared.record(.networkRequest,
				level: (200...299).contains(http.statusCode) ? .info : .error,
				metadata: .init(url: request.url, statusCode: http.statusCode,
					duration: ProcessInfo.processInfo.systemUptime - start, byteCount: data.count))
			return (data, http)
		} catch {
			DiagnosticLogger.shared.record(.networkRequest, level: .error,
				metadata: .init(url: request.url, duration: ProcessInfo.processInfo.systemUptime - start, error: error))
			throw error
		}
	}

	private func fetch<Value: Decodable>(_ type: Value.Type, from resource: ContentEndpoints.Resource,
										 using endpoints: ContentEndpoints? = nil) async throws -> Value {
		let endpoints = try endpoints ?? contentEndpoints()
		let data = try await requestData(resource, using: endpoints)
		do { return try Self.decoder.decode(type, from: data) }
		catch {
			DiagnosticLogger.shared.record(.networkDecodingFailed, level: .error, metadata: .init(url: endpoints.url(for: resource), error: error))
			throw error
		}
	}

	func fetchMusicList() async throws -> [MusicItem] { try await fetch([MusicItem].self, from: .musicList) }
	func fetchLiveList() async throws -> [MusicItem] { try await fetch([MusicItem].self, from: .liveList) }
	func fetchSliceList() async throws -> [MusicItem] { try await fetch([MusicItem].self, from: .sliceList) }
	func fetchXiaMenDish() async throws -> [DishItem] { try await fetch(DishResponse.self, from: .xiamenDishes).dishes }
	func fetchXiamenCategories() async throws -> [String] { try await fetch(CategoriesResponse.self, from: .xiamenCategories).categories }
	func fetchXiamenSnacks() async throws -> [SnackItem] { try await fetch(SnacksResponse.self, from: .xiamenSnacks).snack_groups }
	func fetchMaoRecommendation() async throws -> [DishItem] { try await fetch(DishResponse.self, from: .maoRecommendation).dishes }
	func fetchMarketResources() async throws -> [MarketResourceItem] { try await fetch([MarketResourceItem].self, from: .marketResources) }
	func fetchEvents() async throws -> [EventData] { try await fetch(EventResponse.self, from: .eventInfo).events }
	func fetchQqGroups() async throws -> [QqGroupItem] { try await fetch([QqGroupItem].self, from: .qqGroups) }
	func fetchHanserPickLinks() async throws -> [HanserPickItem] { try await fetch([HanserPickItem].self, from: .hanserPick) }
	func fetchArticleRecommendations() async throws -> [ArticleItem] { try await fetch(ArticleResponse.self, from: .articleRecommendations).Text }

	func fetchAlbums() async throws -> [AlbumData] {
		let endpoints = try contentEndpoints()
		let data = try await requestData(.albumList, using: endpoints)
		do { return try AlbumData.decodeFeed(from: data) }
		catch { DiagnosticLogger.shared.record(.networkDecodingFailed, level: .error, metadata: .init(url: endpoints.url(for: .albumList), error: error)); throw error }
	}

	func fetchGalleryItems() async throws -> [WallpaperItem] {
		let endpoints = try contentEndpoints()
		async let w = fetch([WallpaperItem].self, from: .galleryWallpapers, using: endpoints)
		async let e = fetch([WallpaperItem].self, from: .galleryEmojis, using: endpoints)
		async let c = fetch([WallpaperItem].self, from: .galleryComics, using: endpoints)
		return try await w + e + c
	}

	func getUserInfo() async throws -> UserInfo {
		var req = URLRequest(url: Endpoints.UserInfoURL, cachePolicy: .reloadIgnoringLocalCacheData)
		req.setValue("application/json", forHTTPHeaderField: "Accept")
		req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
		let (data, res) = try await performRequest(req)
		if res.statusCode == 401 || res.statusCode == 403 {
			let err = try? Self.decoder.decode(AccountResponse.self, from: data)
			throw AccountAPIError.rejected(code: res.statusCode, message: err?.bestMessage)
		}
		guard (200...299).contains(res.statusCode) else { throw AccountAPIError.serviceUnavailable }
		let env: UserInfoEnvelope
		do { env = try Self.decoder.decode(UserInfoEnvelope.self, from: data) }
		catch {
			DiagnosticLogger.shared.record(.networkDecodingFailed, level: .error, metadata: .init(url: Endpoints.UserInfoURL, error: error))
			throw AccountAPIError.invalidResponse
		}
		guard env.code == 0 else { throw AccountAPIError.rejected(code: env.code, message: env.bestMessage) }
		guard let info = env.info, info.uid > 0 else { throw AccountAPIError.invalidResponse }
		return info
	}

	private func validateAccountResponse(_ data: Data, response: HTTPURLResponse) throws {
		if response.statusCode == 401 || response.statusCode == 403 {
			let res = try? Self.decoder.decode(AccountResponse.self, from: data)
			throw AccountAPIError.rejected(code: response.statusCode, message: res?.bestMessage)
		}
		guard (200...299).contains(response.statusCode) else {
			if (400...499).contains(response.statusCode),
			   let res = try? Self.decoder.decode(AccountResponse.self, from: data), let msg = res.bestMessage {
				throw AccountAPIError.rejected(code: res.code ?? response.statusCode, message: msg)
			}
			throw AccountAPIError.serviceUnavailable
		}
		let res: AccountResponse
		do { res = try Self.decoder.decode(AccountResponse.self, from: data) }
		catch {
			DiagnosticLogger.shared.record(.networkDecodingFailed, level: .error, metadata: .init(url: response.url ?? Endpoints.iHanClubURL, error: error))
			throw AccountAPIError.invalidResponse
		}
		guard let code = res.code else { throw AccountAPIError.invalidResponse }
		guard code == 0 else { throw AccountAPIError.rejected(code: code, message: res.bestMessage) }
	}

	func login(account: String, password: String) async throws {
		var req = URLRequest(url: Endpoints.UserLoginURL)
		req.httpMethod = "POST"
		req.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
		req.setValue("application/json", forHTTPHeaderField: "Accept")
		let acc = account.addingPercentEncoding(withAllowedCharacters: Self.formAllowed) ?? ""
		let pwd = password.addingPercentEncoding(withAllowedCharacters: Self.formAllowed) ?? ""
		req.httpBody = Data("account=\(acc)&password=\(pwd)".utf8)
		let (data, http) = try await performRequest(req)
		try validateAccountResponse(data, response: http)
		var headers: [String: String] = [:]
		http.allHeaderFields.forEach { if let k = $0.key as? String, let v = $0.value as? String { headers[k] = v } }
		if let url = http.url {
			HTTPCookie.cookies(withResponseHeaderFields: headers, for: url).forEach { HTTPCookieStorage.shared.setCookie($0) }
		}
		CookiePersistence.saveCookies()
	}

	func logout() async throws {
		var req = URLRequest(url: Endpoints.UserLogoutURL); req.httpMethod = "POST"
		let (_, res) = try await performRequest(req)
		guard (200...299).contains(res.statusCode) else { throw URLError(.badServerResponse) }
		CookiePersistence.clearCookies()
	}

	@MainActor
	func getAndPersistUserInfo(in context: ModelContext) async throws -> UserInfo {
		do {
			let info = try await getUserInfo()
			try upsertUserInfo(info, in: context)
			return info
		} catch let err as AccountAPIError {
			if case .rejected = err { throw err }
			if let cached = fetchCachedUserInfo(in: context) {
				DiagnosticLogger.shared.record(.userCacheFallback, level: .warning, metadata: .init(url: Endpoints.UserInfoURL, error: err))
				return cached
			}
			throw err
		} catch {
			if let cached = fetchCachedUserInfo(in: context) {
				DiagnosticLogger.shared.record(.userCacheFallback, level: .warning, metadata: .init(url: Endpoints.UserInfoURL, error: error))
				return cached
			}
			throw error
		}
	}

	@MainActor
	func loginAndPersistUserInfo(account: String, password: String, in context: ModelContext) async throws -> UserInfo {
		try await login(account: account, password: password)
		let info = try await getUserInfo()
		try upsertUserInfo(info, in: context)
		return info
	}

	@MainActor
	func logoutAndClearUserCache(in context: ModelContext) async throws {
		try await logout()
		try context.fetch(FetchDescriptor<UserInfoEntity>()).forEach { context.delete($0) }
		try context.save()
	}

	@MainActor
	private func upsertUserInfo(_ info: UserInfo, in context: ModelContext) throws {
		let uid = info.uid
		var desc = FetchDescriptor<UserInfoEntity>(predicate: #Predicate { $0.uid == uid })
		desc.fetchLimit = 1
		if let existing = try context.fetch(desc).first { existing.update(from: info) }
		else { context.insert(UserInfoEntity(from: info)) }
		try context.save()
	}

	@MainActor
	private func fetchCachedUserInfo(in context: ModelContext) -> UserInfo? {
		var desc = FetchDescriptor<UserInfoEntity>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
		desc.fetchLimit = 1
		return (try? context.fetch(desc).first).map {
			UserInfo(uid: $0.uid, nickname: $0.nickname, avatar: $0.avatar, role: $0.role, status: $0.status,
				exp: $0.exp, contribution: $0.contribution, sign: $0.sign, auth: $0.auth, authentication: $0.authentication,
				location: $0.location, isp: $0.isp, sex: $0.sex, birthday: $0.birthday)
		}
	}
}

private enum CookiePersistence {
	private static let storageKey = "saved_http_cookies"
	private static let allowedDomains = ["2550505.com"]

	static func saveCookies() {
		let cookies = (HTTPCookieStorage.shared.cookies ?? []).filter { c in
			allowedDomains.contains { c.domain.hasSuffix($0) }
		}
		if let data = try? NSKeyedArchiver.archivedData(withRootObject: cookies.compactMap(\.properties), requiringSecureCoding: false) {
			UserDefaults.standard.set(data, forKey: storageKey)
		}
	}

	static func restoreCookies() {
		guard let data = UserDefaults.standard.data(forKey: storageKey),
			  let array = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSArray.self, NSDictionary.self, NSString.self, NSNumber.self, NSDate.self], from: data) as? [[HTTPCookiePropertyKey: Any]] else { return }
		array.compactMap(HTTPCookie.init(properties:)).forEach { HTTPCookieStorage.shared.setCookie($0) }
	}

	static func clearCookies() {
		(HTTPCookieStorage.shared.cookies ?? [])
			.filter { c in allowedDomains.contains { c.domain.hasSuffix($0) } }
			.forEach { HTTPCookieStorage.shared.deleteCookie($0) }
		UserDefaults.standard.removeObject(forKey: storageKey)
	}
}
