import XCTest
import Foundation
import CoreGraphics
import UIKit
@testable import MGAide

final class LyricLayoutMetricsTests: XCTestCase {
	func testPositionsMatchMeasuredMultilineAndTranslatedLyrics() {
		var metrics = LyricLayoutMetrics(count: 4)
		XCTAssertTrue(metrics.update([0: 42, 1: 116, 2: 78, 3: 160]))
		XCTAssertEqual(metrics.positions, [0, 76, 226, 338])
		// Turning translation off or changing the text size shifts all following rows.
		XCTAssertTrue(metrics.update([1: 58, 3: 80]))
		XCTAssertEqual(metrics.positions, [0, 76, 168, 280])
		XCTAssertFalse(metrics.update([1: 58, 3: 80]))
	}

	func testIncompleteMeasurementsAndInvalidGeometryRemainSafe() {
		var metrics = LyricLayoutMetrics(count: 3)
		XCTAssertTrue(metrics.update([2: 80]))
		XCTAssertEqual(metrics.positions, [0, 34, 68])
		XCTAssertFalse(metrics.update([-1: 60, 3: 60, 0: .nan, 1: .infinity, 2: 0]))
		XCTAssertEqual(metrics.heights, [0, 0, 80])
		XCTAssertTrue(metrics.update([0: 40, 1: 60]))
		XCTAssertEqual(metrics.position(at: 2), 168)
		XCTAssertEqual(metrics.position(at: -1), 0)
		XCTAssertEqual(LyricLayoutMetrics(count: 0).position(at: 0), 0)
	}

	func testUpdatePairUpdatesTranslatedMetricsEvenWhenOriginalChangesAndNoTranslationsExist() {
		var orig = LyricLayoutMetrics(count: 4)
		var trans = LyricLayoutMetrics(count: 4)
		XCTAssertTrue(LyricLayoutMetrics.updatePair(
			original: &orig, translated: &trans,
			originalHeights: [0: 45, 1: 90, 2: 45, 3: 135],
			translationHeights: [:]
		))
		// Translated metrics must NEVER be short-circuited to zeros when showTranslation is true.
		XCTAssertEqual(orig.heights, [45, 90, 45, 135])
		XCTAssertEqual(trans.heights, [45, 90, 45, 135])
		XCTAssertEqual(trans.positions, [0, 79, 203, 282])
	}

	func testLongLyricsPreservePositionsForForwardAndBackwardSeeking() {
		let heights = (0..<2_000).map { CGFloat(40 + $0 % 5 * 24) }
		var metrics = LyricLayoutMetrics(count: heights.count)
		metrics.update(Dictionary(uniqueKeysWithValues: heights.enumerated().map { ($0.offset, $0.element) }))
		for index in [0, 1, 1999, 830, 42, 1520, 0] {
			let expected = heights.prefix(index).reduce(CGFloat(0)) { $0 + $1 + 34 }
			XCTAssertEqual(metrics.position(at: index), expected)
		}
	}

	func testCachedLongLyricPositionLookupPerformance() {
		var metrics = LyricLayoutMetrics(count: 2_000)
		metrics.update(Dictionary(uniqueKeysWithValues: (0..<2_000).map { ($0, CGFloat(64)) }))
		measure {
			var total: CGFloat = 0
			for _ in 0..<100 {
				for index in 0..<2_000 { total += metrics.position(at: index) }
			}
			XCTAssertEqual(total, 19_590_200_000)
		}
	}
}

@MainActor
final class PlayerTrackMenuTests: XCTestCase {
	func testPlaybackTicksKeepThePresentedMenuAndTrackChangesRefreshItsOptions() throws {
		let song = try JSONDecoder().decode(MusicItem.self, from: Data(#"{"title":"Track","url":"https://example.test/song.m4a"}"#.utf8))
		let button = UIButton(type: .system)
		let coordinator = PlayerTrackMenu.Coordinator()

		func update(_ track: MusicItem, downloaded: Bool = false, mode: PlayerImmersionMode? = nil,
					language: AppLanguage = .english, tick: Int = 0) {
			coordinator.update(button, content: .init(song: track, isDownloaded: downloaded, immersionMode: mode, language: language)) { _ in
				XCTFail("Unexpected action on tick \(tick)")
			}
		}
		func actions() -> [UIAction] {
			(button.menu?.children ?? []).compactMap { $0 as? UIMenu }
				.flatMap(\.children).compactMap { $0 as? UIAction }
		}

		update(song)
		let presented = try XCTUnwrap(button.menu)
		for tick in 1...24 {
			update(song, tick: tick)
			XCTAssertTrue(button.menu === presented)
		}
		update(song, downloaded: true)
		XCTAssertFalse(button.menu === presented)
		let download = try XCTUnwrap(actions().first { $0.title == AppLanguage.english.text("已下载") })
		XCTAssertTrue(download.attributes.contains(.disabled))

		var next = song
		next.id = UUID()
		next.neteaseLink = "https://music.163.com/song?id=7"
		update(next, mode: .manual, language: .simplifiedChinese)
		XCTAssertTrue(actions().contains { $0.title == "歌曲评论" })
		XCTAssertTrue(actions().contains { $0.title == "手动进入" && $0.state == .on })
		update(next, mode: .automatic, language: .simplifiedChinese)
		XCTAssertTrue(actions().contains { $0.title == "自动进入" && $0.state == .on })
		XCTAssertEqual(button.accessibilityLabel, "更多操作")
	}
}

final class PlayerDownloadStatusTests: XCTestCase {
	private func song(title: String, down: String) -> MusicItem {
		MusicItem(index: 0, title: title, cover: "https://example.com/shared-cover.jpg",
			down: down, url: down, lyrics: "", date: "", year: "", bvId: "", bvLink: "", artist: "歌手", tag: nil)
	}

	func testCachedSongAndOfflineLibraryItemShareTheSameDownload() async throws {
		let key = UUID().uuidString
		let source = URL(string: "https://example.invalid/\(key).m4a")!
		let track = MusicItem(index: 0, title: key, cover: "", down: "https://example.invalid/\(key).mp3",
			url: source.absoluteString, lyrics: "", date: "", year: "", bvId: "", bvLink: "", artist: "Test", tag: nil)
		let audio = FileManager.default.temporaryDirectory.appendingPathComponent(key)
		let bytes = Data("cached audio".utf8)
		try bytes.write(to: audio)
		defer { try? FileManager.default.removeItem(at: audio) }
		try await SongPlaybackCache.shared.commit(track, audio: audio, source: source)
		defer { try? FileManager.default.removeItem(at: SongPlaybackCache.directory(for: source)) }

		let saved = try await MusicDownloadService.downloadSongFile(for: track)
		defer { try? FileManager.default.removeItem(at: saved) }
		XCTAssertEqual(saved.pathExtension, "m4a")
		XCTAssertEqual(try Data(contentsOf: saved), bytes)
		XCTAssertEqual(MusicDownloadService.existingDownloadedFileURL(for: track)?.standardizedFileURL.path, saved.standardizedFileURL.path)

		let localTrack = song(title: key, down: saved.absoluteString)
		let shared = try await MusicDownloadService.downloadSongFile(for: localTrack)
		XCTAssertEqual(shared.resolvingSymlinksInPath().path, saved.resolvingSymlinksInPath().path)
	}

	func testFinishingPreviousDownloadDoesNotMarkCurrentSongDownloaded() {
		let first = song(title: "A", down: "https://example.com/a.mp3")
		let second = song(title: "B", down: "https://example.com/b.mp3")
		var status = PlayerDownloadStatus()
		status.setDownloaded(false, for: second) // Switched to B while A was downloading.
		status.setDownloaded(true, for: first)
		XCTAssertTrue(status.isDownloaded(first))
		XCTAssertFalse(status.isDownloaded(second), "Sharing artwork must not share download state")
	}

	func testReloadedSongKeepsIdentityAndMissingFileClearsOnlyThatSong() {
		let first = song(title: "A", down: "https://example.com/a.mp3")
		let reloaded = song(title: "A", down: "https://example.com/a.mp3")
		let second = song(title: "B", down: "https://example.com/b.mp3")
		var status = PlayerDownloadStatus()
		status.setDownloaded(true, for: first)
		status.setDownloaded(true, for: second)
		XCTAssertNotEqual(first.id, reloaded.id)
		XCTAssertTrue(status.isDownloaded(reloaded))
		status.setDownloaded(false, for: reloaded)
		XCTAssertFalse(status.isDownloaded(first))
		XCTAssertTrue(status.isDownloaded(second))
	}
}

final class ListeningHistoryNavigationTests: XCTestCase {
	private var calendar: Calendar {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = TimeZone(secondsFromGMT: 0)!
		calendar.firstWeekday = 2
		calendar.minimumDaysInFirstWeek = 4
		return calendar
	}

	private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
		calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
	}

	func testChangingModeWithinCurrentPeriodCannotAdvanceToFuture() {
		let now = date(2026, 9, 24)
		let yesterday = date(2026, 9, 23)
		for mode in [HistoryViewMode.week, .month, .year] {
			XCTAssertNil(mode.shiftedDate(from: yesterday, direction: 1, now: now, calendar: calendar))
		}
		XCTAssertNil(HistoryViewMode.day.shiftedDate(from: now, direction: 1, now: now, calendar: calendar))
	}

	func testReturningFromPastPeriodClampsFutureDayAndTimeToNow() {
		let now = date(2026, 9, 24, hour: 1)
		let cases: [(HistoryViewMode, Date)] = [
			(.day, date(2026, 9, 23, hour: 23)), (.week, date(2026, 9, 20)),
			(.month, date(2026, 8, 31)), (.year, date(2025, 12, 31))
		]
		for (mode, previous) in cases {
			XCTAssertEqual(mode.shiftedDate(from: previous, direction: 1, now: now, calendar: calendar), now)
		}
	}

	func testPreviousDayCanReturnAcrossMidnightWithoutWaiting24Hours() {
		let now = date(2026, 9, 24, hour: 1)
		let previous = date(2026, 9, 23, hour: 23)
		XCTAssertEqual(HistoryViewMode.day.shiftedDate(from: previous, direction: 1, now: now, calendar: calendar), now)
		XCTAssertEqual(HistoryViewMode.day.shiftedDate(from: now, direction: -1, now: now, calendar: calendar), date(2026, 9, 23, hour: 1))
	}
}

final class AppUpdateTests: XCTestCase {
	func testVersionComparisonUsesNumericComponentsAndIgnoresBuildMetadata() throws {
		XCTAssertEqual(AppReleaseVersion("v1.0.0"), AppReleaseVersion("1.0"))
		XCTAssertEqual(AppReleaseVersion("1.0.0+12"), AppReleaseVersion("1.0.0+15"))
		XCTAssertEqual(AppReleaseVersion("v8.5.001"), AppReleaseVersion("8.5.1"))
		XCTAssertGreaterThan(try XCTUnwrap(AppReleaseVersion("8.5.002")), try XCTUnwrap(AppReleaseVersion("8.5.001")))
		XCTAssertGreaterThan(try XCTUnwrap(AppReleaseVersion("8.5.001")), try XCTUnwrap(AppReleaseVersion("1.0")))
		XCTAssertGreaterThan(try XCTUnwrap(AppReleaseVersion("v1.10.0")), try XCTUnwrap(AppReleaseVersion("1.9.9")))
		for invalid in ["", "latest", "1..0", "-1.0", "1.0-beta", "1.0.0.0.0"] {
			XCTAssertNil(AppReleaseVersion(invalid))
		}
	}

	@MainActor
	func testBetaCanUpgradeToSameNumberedStableRelease() async {
		let model = AppUpdateViewModel()
		func release(_ version: String) -> AppRelease {
			AppRelease(version: version, notes: "", url: GitHubAppUpdateService.releasesURL)
		}
		let older = release("v8.5.001")
		await model.check(using: StubUpdateService { older }, currentVersion: "8.6.0-beta")
		XCTAssertEqual(model.state, .upToDate)
		let stable = release("v8.6.0")
		await model.check(using: StubUpdateService { stable }, currentVersion: "8.6.0-beta")
		XCTAssertEqual(model.state, .available(stable))
	}

	@MainActor
	func testUnavailableReleaseDoesNotReportUpToDateAndCanRetry() async {
		let model = AppUpdateViewModel()
		await model.check(using: StubUpdateService { throw AppUpdateError.releaseUnavailable }, currentVersion: "1.0")
		XCTAssertEqual(model.state, .failed(AppUpdateError.releaseUnavailable.localizedDescription))
		XCTAssertNil(model.latestRelease)
		let release = AppRelease(version: "v8.5.001", notes: "首次正式发布", url: GitHubAppUpdateService.releasesURL)
		await model.check(using: StubUpdateService { release }, currentVersion: "1.0")
		XCTAssertEqual(model.state, .available(release))
		XCTAssertEqual(model.latestRelease, release)
	}

	@MainActor
	func testCurrentAndNewerInstalledVersionsKeepReleaseDetailsWithoutOfferingDowngrade() async {
		let model = AppUpdateViewModel()
		let release = AppRelease(version: "v8.5.001", notes: "首次正式发布", url: GitHubAppUpdateService.releasesURL)
		for installed in ["8.5.001", "8.5.1", "8.5.002"] {
			await model.check(using: StubUpdateService { release }, currentVersion: installed)
			XCTAssertEqual(model.state, .upToDate)
			XCTAssertEqual(model.latestRelease, release, "The current release still needs notes and download access")
		}
	}

	@MainActor
	func testNextAndroidStyleVersionIsOfferedAsAnUpdate() async {
		let model = AppUpdateViewModel()
		let release = AppRelease(version: "v8.5.002", notes: "修复", url: GitHubAppUpdateService.releasesURL)
		await model.check(using: StubUpdateService { release }, currentVersion: "8.5.001")
		XCTAssertEqual(model.state, .available(release))
	}

	@MainActor
	func testFailedRecheckClearsStaleReleaseDetails() async {
		let model = AppUpdateViewModel()
		let release = AppRelease(version: "v8.5.001", notes: "", url: GitHubAppUpdateService.releasesURL)
		await model.check(using: StubUpdateService { release }, currentVersion: "8.5.001")
		await model.check(using: StubUpdateService { throw AppUpdateError.serverUnavailable }, currentVersion: "8.5.001")
		XCTAssertEqual(model.state, .failed(AppUpdateError.serverUnavailable.localizedDescription))
		XCTAssertNil(model.latestRelease)
	}

	@MainActor
	func testInvalidInstalledVersionDoesNotOfferAnUpdate() async {
		let model = AppUpdateViewModel()
		let release = AppRelease(version: "v8.5.001", notes: "", url: GitHubAppUpdateService.releasesURL)
		await model.check(using: StubUpdateService { release }, currentVersion: "unknown")
		XCTAssertEqual(model.state, .failed(AppUpdateError.invalidVersion.localizedDescription))
		XCTAssertNil(model.latestRelease)
	}

	@MainActor
	func testCancellationReturnsToIdleWithoutAnError() async {
		let model = AppUpdateViewModel()
		await model.check(using: StubUpdateService { throw CancellationError() }, currentVersion: "8.5.001")
		XCTAssertEqual(model.state, .idle)
		XCTAssertNil(model.latestRelease)
	}

	func testGitHubServiceDecodesPublishedReleaseNotesAndIPA() async throws {
		var payload = releasePayload()
		payload["assets"] = [
			asset(name: "MGAide.ipa.sha256", url: downloadURL + ".sha256"),
			asset(name: "MGAide.ipa", url: downloadURL)
		]
		let session = session(payload: payload)
		defer { session.invalidateAndCancel() }
		let release = try await GitHubAppUpdateService(session: session).latestRelease()
		XCTAssertEqual(release.version, "v8.5.001")
		XCTAssertEqual(release.notes, "首次正式发布\n修复界面问题")
		XCTAssertEqual(release.url.lastPathComponent, "v8.5.001")
		XCTAssertEqual(release.downloadURL?.absoluteString, downloadURL)
	}

	func testGitHubServiceKeepsReleasePageWhenNotesAndAssetsAreMissing() async throws {
		var payload = releasePayload()
		payload["body"] = NSNull()
		payload.removeValue(forKey: "assets")
		let session = session(payload: payload)
		defer { session.invalidateAndCancel() }
		let release = try await GitHubAppUpdateService(session: session).latestRelease()
		XCTAssertEqual(release.notes, "")
		XCTAssertNil(release.downloadURL)
		XCTAssertEqual(release.url.lastPathComponent, "v8.5.001")
	}

	func testGitHubServiceIgnoresUntrustedOrIncompleteIPAAssets() async throws {
		let assets = [
			asset(name: "MGAide.ipa", url: "https://example.com/MGAide.ipa"),
			asset(name: "MGAide.ipa", url: downloadURL.replacingOccurrences(of: "https:", with: "http:")),
			asset(name: "MGAide.ipa", url: downloadURL.replacingOccurrences(of: "v8.5.001", with: "v8.5.002")),
			asset(name: "MGAide.ipa", url: downloadURL, state: "starter"),
			asset(name: "MGAide.zip", url: downloadURL),
			asset(name: "MGAide.ipa", url: downloadURL + ".sha256")
		]
		var payload = releasePayload()
		payload["assets"] = assets
		let session = session(payload: payload)
		defer { session.invalidateAndCancel() }
		let release = try await GitHubAppUpdateService(session: session).latestRelease()
		XCTAssertNil(release.downloadURL)
	}

	func testGitHubServiceMapsHTTPFailuresToActionableErrors() async {
		let cases: [(Int, [String: String], AppUpdateError)] = [
			(404, [:], .releaseUnavailable),
			(403, [:], .accessDenied),
			(403, ["X-RateLimit-Remaining": "0"], .rateLimited),
			(403, ["Retry-After": "60"], .rateLimited),
			(429, [:], .rateLimited),
			(500, [:], .serverUnavailable),
			(503, [:], .serverUnavailable)
		]
		for (status, headers, expected) in cases {
			let session = session(status: status, responseHeaders: headers)
			defer { session.invalidateAndCancel() }
			do {
				_ = try await GitHubAppUpdateService(session: session).latestRelease()
				XCTFail("HTTP \(status) must not become an update result")
			} catch {
				XCTAssertEqual(error as? AppUpdateError, expected)
			}
		}
	}

	func testGitHubServiceRejectsUnpublishedOrInvalidReleases() async {
		let cases: [(String, Any, AppUpdateError)] = [
			("prerelease", true, .invalidRelease), ("draft", true, .invalidRelease),
			("tag_name", "nightly", .invalidVersion),
			("html_url", "https://example.com/releases/v8.5.001", .invalidRelease)
		]
		for (key, value, expected) in cases {
			var payload = releasePayload()
			payload[key] = value
			let session = session(payload: payload)
			defer { session.invalidateAndCancel() }
			do {
				_ = try await GitHubAppUpdateService(session: session).latestRelease()
				XCTFail("Only comparable published releases should be offered")
			} catch {
				XCTAssertEqual(error as? AppUpdateError, expected)
			}
		}
	}

	func testGitHubServiceReportsMalformedJSONAsInvalidRelease() async {
		let session = session(rawBody: Data("not JSON".utf8))
		defer { session.invalidateAndCancel() }
		do {
			_ = try await GitHubAppUpdateService(session: session).latestRelease()
			XCTFail("Malformed JSON must not become an update result")
		} catch {
			XCTAssertEqual(error as? AppUpdateError, .invalidRelease)
		}
	}

	private let downloadURL = "https://github.com/\(GitHubAppUpdateService.repository)/releases/download/v8.5.001/MGAide.ipa"

	private func releasePayload() -> [String: Any] {
		[
			"tag_name": "v8.5.001",
			"html_url": "https://github.com/\(GitHubAppUpdateService.repository)/releases/tag/v8.5.001",
			"body": "首次正式发布\n修复界面问题", "draft": false, "prerelease": false, "assets": []
		]
	}

	private func asset(name: String, url: String, state: String = "uploaded") -> [String: String] {
		["name": name, "state": state, "browser_download_url": url]
	}

	private func session(status: Int = 200, payload: [String: Any]? = nil,
		responseHeaders: [String: String] = [:], rawBody: Data? = nil) -> URLSession {
		let configuration = URLSessionConfiguration.ephemeral
		configuration.protocolClasses = [UpdateReleaseURLProtocol.self]
		let body = rawBody ?? (try! JSONSerialization.data(withJSONObject: payload ?? releasePayload()))
		let headers = try! JSONSerialization.data(withJSONObject: responseHeaders)
		configuration.httpAdditionalHeaders = [
			"X-Test-Status": String(status), "X-Test-Body": body.base64EncodedString(),
			"X-Test-Response-Headers": headers.base64EncodedString()
		]
		return URLSession(configuration: configuration)
	}
}

private struct StubUpdateService: AppUpdateServiceProtocol {
	var load: () async throws -> AppRelease
	func latestRelease() async throws -> AppRelease { try await load() }
}

private final class UpdateReleaseURLProtocol: URLProtocol {
	override class func canInit(with request: URLRequest) -> Bool { true }
	override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
	override func startLoading() {
		XCTAssertEqual(request.url?.absoluteString, "https://api.github.com/repos/\(GitHubAppUpdateService.repository)/releases/latest")
		XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
		XCTAssertEqual(request.value(forHTTPHeaderField: "X-GitHub-Api-Version"), "2026-03-10")
		XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "MGAide-iOS")
		XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"), "Public releases must not require a bundled token")
		let status = Int(request.value(forHTTPHeaderField: "X-Test-Status") ?? "500") ?? 500
		let data = Data(base64Encoded: request.value(forHTTPHeaderField: "X-Test-Body") ?? "")!
		let headerData = Data(base64Encoded: request.value(forHTTPHeaderField: "X-Test-Response-Headers") ?? "")!
		let headers = try! JSONSerialization.jsonObject(with: headerData) as! [String: String]
		let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
		client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
		client?.urlProtocol(self, didLoad: data)
		client?.urlProtocolDidFinishLoading(self)
	}
	override func stopLoading() {}
}
