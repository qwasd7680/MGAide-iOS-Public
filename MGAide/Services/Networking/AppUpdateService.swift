import Foundation

struct AppRelease: Equatable {
	let version, notes: String; let url: URL; let downloadURL: URL?
	init(version: String, notes: String, url: URL, downloadURL: URL? = nil) {
		self.version = version; self.notes = notes; self.url = url; self.downloadURL = downloadURL
	}
}

protocol AppUpdateServiceProtocol { func latestRelease() async throws -> AppRelease }

enum AppUpdateError: LocalizedError, Equatable {
	case releaseUnavailable, rateLimited, accessDenied, serverUnavailable, invalidRelease, invalidVersion
	var errorDescription: String? {
		switch self {
		case .releaseUnavailable: "暂时无法获取公开的正式版本，请稍后重试或查看发布页面。"
		case .rateLimited: "检查过于频繁，请稍后重试。"
		case .accessDenied: "GitHub 暂时拒绝了检查请求，请稍后重试或查看发布页面。"
		case .serverUnavailable: "GitHub 服务暂时不可用，请稍后重试。"
		case .invalidRelease: "版本信息暂时不可用，请稍后重试。"
		case .invalidVersion: "无法比较版本号，请到发布页面查看最新版本。"
		}
	}
}

/// Stable release tags accept v1.2.3 or 8.5.001; numeric components ignore leading zeros.
struct AppReleaseVersion: Comparable {
	private let components: [Int]
	init?(_ value: String) {
		var s = value.trimmingCharacters(in: .whitespacesAndNewlines)
		if s.first == "v" || s.first == "V" { s.removeFirst() }
		guard s.range(of: #"^[0-9]+(?:\.[0-9]+){0,3}(?:\+[0-9A-Za-z.-]+)?$"#, options: .regularExpression) != nil else { return nil }
		let parts = s.split(separator: "+", maxSplits: 1)[0].split(separator: "."), nums = parts.compactMap { Int($0) }
		guard nums.count == parts.count else { return nil }
		components = nums + Array(repeating: 0, count: 4 - nums.count)
	}
	static func < (lhs: Self, rhs: Self) -> Bool { lhs.components.lexicographicallyPrecedes(rhs.components) }
}

struct GitHubAppUpdateService: AppUpdateServiceProtocol {
	static let repository = "qwasd7680/MGAide_iOS_Releases"
	static let releasesURL = URL(string: "https://github.com/\(repository)/releases")!
	private static let latestURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
	private let session: URLSession
	init(session: URLSession = .shared) { self.session = session }

	func latestRelease() async throws -> AppRelease {
		var req = URLRequest(url: Self.latestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
		req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
		req.setValue("2026-03-10", forHTTPHeaderField: "X-GitHub-Api-Version")
		req.setValue("MGAide-iOS", forHTTPHeaderField: "User-Agent")
		let (data, response) = try await session.data(for: req)
		guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
		switch http.statusCode {
		case 200: break
		case 404: throw AppUpdateError.releaseUnavailable
		case 429: throw AppUpdateError.rateLimited
		case 403: throw (http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" || http.value(forHTTPHeaderField: "Retry-After") != nil) ? AppUpdateError.rateLimited : AppUpdateError.accessDenied
		case 500...599: throw AppUpdateError.serverUnavailable
		default: throw URLError(.badServerResponse)
		}
		guard let release = try? JSONDecoder().decode(ReleaseResponse.self, from: data), !release.draft, !release.prerelease,
			  release.html_url.scheme == "https", release.html_url.host == "github.com",
			  release.html_url.path.hasPrefix("/\(Self.repository)/releases/") else { throw AppUpdateError.invalidRelease }
		guard AppReleaseVersion(release.tag_name) != nil else { throw AppUpdateError.invalidVersion }
		let downloadURL = (release.assets ?? []).first {
			$0.state == "uploaded" && $0.name.lowercased().hasSuffix(".ipa") && $0.browser_download_url.scheme == "https"
				&& $0.browser_download_url.host == "github.com" && $0.browser_download_url.pathExtension.lowercased() == "ipa"
				&& $0.browser_download_url.path.hasPrefix("/\(Self.repository)/releases/download/\(release.tag_name)/")
		}?.browser_download_url
		return AppRelease(version: release.tag_name, notes: release.body ?? "", url: release.html_url, downloadURL: downloadURL)
	}
	private struct ReleaseResponse: Decodable { let tag_name: String; let html_url: URL; let body: String?; let draft, prerelease: Bool; let assets: [Asset]? }
	private struct Asset: Decodable { let name, state: String; let browser_download_url: URL }
}
