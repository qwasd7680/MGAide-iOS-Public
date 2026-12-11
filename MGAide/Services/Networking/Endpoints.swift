import Foundation

enum Endpoints {
	static let iHanClubURL = URL(string: "https://2550505.com/")!
	static let UserInfoURL = iHanClubURL.appendingPathComponent("user/info")
	static let UserLoginURL = iHanClubURL.appendingPathComponent("auth/login")
	static let UserLogoutURL = iHanClubURL.appendingPathComponent("auth/loginout")
}

/// A local override takes precedence over the build-time default.
struct ContentEndpoints {
	static let preferenceKey = "mgaide.contentBaseURL"
	private static let buildDefault = Bundle.main.object(forInfoDictionaryKey: "MGAideContentBaseURL") as? String

	let baseURL: URL

	enum Resource: String {
		case albumList = "2025/11/26/jnGiVAXj_album_per.json"
		case musicList = "2025/11/01/wOOe3Tip_Quku.json"
		case liveList = "2025/11/18/usoAfCjR_mus live.json"
		case sliceList = "2025/11/18/kZOaJxZX_mus zb.json"
		case xiamenDishes = "2026/01/22/g5Kn9rZd_xiamen_dishes.json"
		case xiamenCategories = "2026/01/22/bhI29Uma_xiamen_categories.json"
		case xiamenSnacks = "2026/01/22/mkBStw1I_xiamen_snacks.json"
		case hanserPick = "2026/01/27/3lVmy4nX_%E6%86%A8%E6%8E%A8%E9%80%89%E6%8B%A9.json"
		case maoRecommendation = "2026/01/27/vel4pveW_xiamen_mgrm.json"
		case materialList = "2025/11/18/fB6dFqRM_mus%20sc.json"
		case galleryWallpapers = "2026/01/31/KmkeJOVK_trpic.json"
		case galleryEmojis = "2026/03/12/15PAfhCz_tremoji.json"
		case galleryComics = "2026/03/12/w5nxNtou_trcomic.json"
		case marketResources = "2026/01/28/NKsF18iX_MarketResources.json"
		case eventInfo = "2026/05/17/dhf7QOgZ_%E6%B4%BB%E5%8A%A8%E6%83%85%E6%8A%A5.json"
		case qqGroups = "2026/01/15/Vq8KhXmd_QQGroup.json"
		case articleRecommendations = "2026/05/17/NN7vkXWu_%E6%8E%A8%E8%8D%90%E6%96%87%E7%AB%A0.json"
		case memorialDays = "2026/09/11/avDjqoAp_%E7%BA%AA%E5%BF%B5%E6%97%A5.json"
	}

	enum ConfigurationError: LocalizedError {
		case missingBaseURL

		var errorDescription: String? { String(localized: "请在设置中填写内容源 Base URL。") }
	}

	static var current: Self? {
		configuredURL().map(Self.init(baseURL:))
	}

	static func configuredURL(defaults: UserDefaults = .standard, fallback: String? = buildDefault) -> URL? {
		defaults.string(forKey: preferenceKey).flatMap(validatedURL)
			?? fallback.flatMap(validatedURL)
	}

	static func validatedURL(_ value: String) -> URL? {
		let address = value.trimmingCharacters(in: .whitespacesAndNewlines)
		let invalidCharacters = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
		let invalidHostCharacters = invalidCharacters.union(CharacterSet(charactersIn: "/\\?#@"))
		guard !address.unicodeScalars.contains(where: invalidCharacters.contains),
			  var components = URLComponents(string: address), components.scheme?.lowercased() == "https",
			  let host = components.host, !host.isEmpty, !host.unicodeScalars.contains(where: invalidHostCharacters.contains),
			  components.user == nil, components.password == nil, components.query == nil, components.fragment == nil,
			  components.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
		components.scheme = "https"
		while components.percentEncodedPath.hasSuffix("/") { components.percentEncodedPath.removeLast() }
		return components.url
	}

	static func requireCurrent() throws -> Self {
		guard let current else { throw ConfigurationError.missingBaseURL }
		return current
	}

	func url(for resource: Resource) -> URL {
		url(forPath: resource.rawValue)
	}

	func url(forPath path: String) -> URL {
		baseURL.appendingPathComponent(path.removingPercentEncoding ?? path, isDirectory: false)
	}

	func request(for resource: Resource, cachePolicy: URLRequest.CachePolicy = .useProtocolCachePolicy,
				 timeoutInterval: TimeInterval = 60) -> URLRequest {
		var request = URLRequest(url: url(for: resource), cachePolicy: cachePolicy, timeoutInterval: timeoutInterval)
		request.httpShouldHandleCookies = false
		return request
	}
}
