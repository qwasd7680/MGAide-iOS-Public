import XCTest
import Network
import SwiftData
import AVFoundation
import Combine
import ImageIO
import UIKit
import SwiftUI
@testable import MGAide

private extension MusicItem {
    init(index: Int = 0, title: String, artist: String, date: String = "", year: String = "") {
        self.init(index: index, title: title, cover: "", down: "", url: "", lyrics: "",
                  date: date, year: year, bvId: "", bvLink: "", artist: artist, tag: nil)
    }
}

final class AudioHomeViewModelTests: XCTestCase {
    @MainActor
    func testLoadFillsMusicItems() async {
        let viewModel = AudioHomeViewModel()
        let client = MockAPIClient()

        await viewModel.load(using: client)

        XCTAssertEqual(viewModel.musicItems.count, 2)
        XCTAssertEqual(viewModel.musicItems.first?.title, "Unit Test Song")
    }
}

private struct MockAPIClient: APIClientProtocol {
    var albumLoader: (() async throws -> [AlbumData])?
    func fetchAlbums() async throws -> [AlbumData] { try await albumLoader?() ?? [] }
    var musicLoader: (() async throws -> [MusicItem])?
    var liveLoader: (() async throws -> [MusicItem])?
    var sliceLoader: (() async throws -> [MusicItem])?
    var galleryLoader: (() async throws -> [WallpaperItem])?
    var dishLoader: (() async throws -> [DishItem])?
    var categoryLoader: (() async throws -> [String])?
    func fetchMusicList() async throws -> [MusicItem] {
        if let musicLoader { return try await musicLoader() }
        return [
            MusicItem(title: "Unit Test Song", artist: "Tester"),
            MusicItem(title: "Second Song", artist: "Tester")
        ]
    }

    func fetchXiaMenDish() async throws -> [DishItem] { try await dishLoader?() ?? [] }
    func fetchXiamenSnacks() async throws -> [SnackItem] { [] }
    func fetchXiamenCategories() async throws -> [String] { try await categoryLoader?() ?? [] }
    func fetchMaoRecommendation() async throws -> [DishItem] { [] }
    func fetchSliceList() async throws -> [MusicItem] { try await sliceLoader?() ?? [] }
    func fetchLiveList() async throws -> [MusicItem] { try await liveLoader?() ?? [] }
    func fetchGalleryItems() async throws -> [WallpaperItem] { try await galleryLoader?() ?? [] }
    func fetchMarketResources() async throws -> [MarketResourceItem] { [] }
    func fetchEvents() async throws -> [EventData] { [] }
    func fetchQqGroups() async throws -> [QqGroupItem] { [] }
    func fetchHanserPickLinks() async throws -> [HanserPickItem] { [] }
    func fetchArticleRecommendations() async throws -> [ArticleItem] { [] }

    func getUserInfo() async throws -> UserInfo {
        UserInfo(uid: 0, nickname: "", avatar: "", role: 0, status: 0, exp: 0, contribution: 0, sign: "", auth: 0, authentication: "", location: "", isp: "", sex: 0, birthday: 0)
    }

    func login(account: String, password: String) async throws {}
    func logout() async throws {}

    @MainActor
    func logoutAndClearUserCache(in context: ModelContext) async throws {}

    @MainActor
    func getAndPersistUserInfo(in context: ModelContext) async throws -> UserInfo {
        UserInfo(uid: 0, nickname: "", avatar: "", role: 0, status: 0, exp: 0, contribution: 0, sign: "", auth: 0, authentication: "", location: "", isp: "", sex: 0, birthday: 0)
    }

    @MainActor
    func loginAndPersistUserInfo(account: String, password: String, in context: ModelContext) async throws -> UserInfo {
        UserInfo(uid: 0, nickname: "", avatar: "", role: 0, status: 0, exp: 0, contribution: 0, sign: "", auth: 0, authentication: "", location: "", isp: "", sex: 0, birthday: 0)
    }
}

private final class AccountResponseURLProtocol: URLProtocol {
    struct Response {
        var status = 200
        let body: String
        var host: String?
    }
    private static let lock = NSLock()
    private static var responses: [String: [String: Response]] = [:]

    static func register(_ values: [String: Response], id: String) {
        lock.lock()
        defer { lock.unlock() }
        responses[id] = values
    }

    static func unregister(_ id: String) {
        lock.lock()
        defer { lock.unlock() }
        responses[id] = nil
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock()
        let result = Self.responses[request.value(forHTTPHeaderField: "X-Account-Test") ?? ""]?[request.url?.path ?? ""]
        Self.lock.unlock()
        guard let result, let url = request.url, result.host == nil || result.host == url.host,
              let response = HTTPURLResponse(url: url, statusCode: result.status, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(result.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
final class AccountResponseTests: XCTestCase {
    private func withClient(_ responses: [String: AccountResponseURLProtocol.Response],
                            contentEndpoints: @escaping () throws -> ContentEndpoints = ContentEndpoints.requireCurrent,
                            operation: (APIClient) async throws -> Void) async throws {
        let id = UUID().uuidString
        AccountResponseURLProtocol.register(responses, id: id)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AccountResponseURLProtocol.self]
        configuration.httpCookieStorage = nil
        configuration.httpAdditionalHeaders = ["X-Account-Test": id]
        let session = URLSession(configuration: configuration)
        defer {
            session.invalidateAndCancel()
            AccountResponseURLProtocol.unregister(id)
        }
        try await operation(APIClient(session: session, contentEndpoints: contentEndpoints))
    }

    func testContentRequestsUseLatestSavedAddressAndKeepAccountRequestsOnTheirHost() async throws {
        let suite = "ContentSourceTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let musicPath = "/2025/11/01/wOOe3Tip_Quku.json"
        try await withClient([
            "/original" + musicPath: .init(body: "[]", host: "build.example"),
            "/mirror" + musicPath: .init(body: "[]", host: "content.example"),
            "/user/info": .init(status: 401, body: #"{"code":401}"#, host: Endpoints.iHanClubURL.host)
        ], contentEndpoints: {
            let url = try XCTUnwrap(ContentEndpoints.configuredURL(defaults: defaults, fallback: "https://build.example/original/"))
            return ContentEndpoints(baseURL: url)
        }) { client in
            let defaultItems = try await client.fetchMusicList()
            XCTAssertTrue(defaultItems.isEmpty)
            defaults.set("https://content.example/mirror/", forKey: ContentEndpoints.preferenceKey)
            let customItems = try await client.fetchMusicList()
            XCTAssertTrue(customItems.isEmpty)
            do {
                _ = try await client.getUserInfo()
                XCTFail("Expected the account service's rejection")
            } catch {
                XCTAssertEqual(error as? AccountAPIError, .rejected(code: 401, message: nil))
            }
        }
    }

    func testContentAddressValidationAndEncoding() throws {
        let base = try XCTUnwrap(ContentEndpoints.validatedURL("  HTTPS://content.example:8443/uploads///\n"))
        XCTAssertEqual(base.absoluteString, "https://content.example:8443/uploads")
        let endpoints = ContentEndpoints(baseURL: base)
        XCTAssertEqual(endpoints.url(for: .liveList).absoluteString,
                       base.absoluteString + "/2025/11/18/usoAfCjR_mus%20live.json")
        XCTAssertEqual(endpoints.url(forPath: "guide/%E4%BB%8B%E7%BB%8D.png").absoluteString,
                       base.absoluteString + "/guide/%E4%BB%8B%E7%BB%8D.png")
        XCTAssertFalse(endpoints.request(for: .musicList).httpShouldHandleCookies)
        for address in ["", "/local/path", "http://content.example", "https://", "https://bad host/", "https://%20/",
                        "https://user:password@content.example", "https://content.example/?token=test",
                        "https://content.example/#section", "https://content.example:99999"] {
            XCTAssertNil(ContentEndpoints.validatedURL(address), address)
        }
    }

    func testBundledRegionalImagesResolveAgainstCustomAddress() throws {
        let lua = try XCTUnwrap(decodeGzipBase64(sacredSiteRegionLuaGzipBase64))
        let paths = parseSacredSiteItems(from: lua).flatMap { item -> [String] in
            if case .imageRow(let paths) = item { return paths }
            return []
        }
        XCTAssertFalse(paths.isEmpty)
        XCTAssertFalse(lua.contains("src=\"https://"))
        let base = try XCTUnwrap(ContentEndpoints.validatedURL("https://content.example/uploads/"))
        let endpoints = ContentEndpoints(baseURL: base)
        for path in paths {
            XCTAssertTrue(endpoints.url(forPath: path).absoluteString.hasPrefix("https://content.example/uploads/"))
            XCTAssertFalse(path.contains("://"))
        }
    }

    func testHTTP200LoginRejectionUsesServerMessage() async throws {
        try await withClient(["/auth/login": .init(body: #"{"code":400,"msg":"账号或密码错误"}"#)]) { client in
            do {
                try await client.login(account: "test", password: "wrong")
                XCTFail("An HTTP 200 response does not prove authentication succeeded")
            } catch {
                XCTAssertEqual(error as? AccountAPIError, .rejected(code: 400, message: "账号或密码错误"))
                XCTAssertEqual(error.localizedDescription, "账号或密码错误")
            }
        }
    }

    func testExpiredSessionIsCheckedBeforeDecodingInfo() async throws {
        for status in [200, 401] {
            try await withClient(["/user/info": .init(status: status, body: #"{"code":401,"msg":"请重新登录"}"#)]) { client in
                do {
                    _ = try await client.getUserInfo()
                    XCTFail("The missing info key is an authentication error")
                } catch {
                    XCTAssertEqual(error as? AccountAPIError, .rejected(code: 401, message: "请重新登录"))
                }
            }
        }
    }

    func testInvalidLoginResponseIsNotAccepted() async throws {
        for body in ["", "<html>unavailable</html>", "{}"] {
            try await withClient(["/auth/login": .init(body: body)]) { client in
                do {
                    try await client.login(account: "test", password: "test")
                    XCTFail("A missing application status must not be accepted as success")
                } catch {
                    XCTAssertEqual(error as? AccountAPIError, .invalidResponse)
                }
            }
        }
    }

    func testAccountServiceHTTPFailureHasReadableError() async throws {
        try await withClient(["/user/info": .init(status: 503, body: "<html>unavailable</html>")]) { client in
            do {
                _ = try await client.getUserInfo()
                XCTFail("HTTP failure must not be decoded as a profile")
            } catch {
                XCTAssertEqual(error as? AccountAPIError, .serviceUnavailable)
                XCTAssertEqual(error.localizedDescription, "账号服务暂时不可用，请稍后重试")
            }
        }
    }

    func testUnsetProfileDetailsCanBeMissingOrNull() async throws {
        for info in [#"{"uid":42,"nickname":"测试用户"}"#,
                     #"{"uid":42,"nickname":"测试用户","avatar":null,"authentication":null,"isp":null,"birthday":null}"#] {
            try await withClient(["/user/info": .init(body: "{\"code\":0,\"info\":\(info)}")]) { client in
                let user = try await client.getUserInfo()
                XCTAssertEqual(user.uid, 42)
                XCTAssertEqual(user.nickname, "测试用户")
                XCTAssertEqual(user.avatar, "")
                XCTAssertEqual(user.authentication, "")
                XCTAssertEqual(user.isp, "")
                XCTAssertEqual(user.birthday, 0)
            }
        }
    }

    func testInvalidAccountResponseHasReadableError() async throws {
        for body in ["", "<html>unavailable</html>", #"{"code":0}"#,
                     #"{"code":0,"info":{"nickname":"无身份"}}"#,
                     #"{"code":0,"info":{"uid":0,"nickname":"无身份"}}"#] {
            try await withClient(["/user/info": .init(body: body)]) { client in
                do {
                    _ = try await client.getUserInfo()
                    XCTFail("Missing identity must never create a logged-in user")
                } catch {
                    XCTAssertEqual(error as? AccountAPIError, .invalidResponse)
                    XCTAssertEqual(error.localizedDescription, "服务器返回的账号资料不完整，请稍后重试")
                }
            }
        }
    }

    func testLoginNeverFallsBackToCachedUserWhenVerificationFails() async throws {
        for body in [#"{"code":401,"msg":"登录已过期"}"#, #"{"code":0}"#] {
            let container = try ModelContainer(for: UserInfoEntity.self,
                configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            let context = container.mainContext
            context.insert(UserInfoEntity(uid: 7, nickname: "旧账号", avatar: "", role: 0, status: 0,
                exp: 0, contribution: 0, sign: "", auth: 0, authentication: "", location: "", isp: "", sex: 0, birthday: 0))
            try context.save()
            try await withClient(["/auth/login": .init(body: #"{"code":0}"#),
                                  "/user/info": .init(body: body)]) { client in
                do {
                    _ = try await client.loginAndPersistUserInfo(account: "new", password: "test", in: context)
                    XCTFail("An old cached user must not make a failed login appear successful")
                } catch {
                    XCTAssertNotNil(error as? AccountAPIError)
                }
                let users = try context.fetch(FetchDescriptor<UserInfoEntity>())
                XCTAssertEqual(users.count, 1)
                XCTAssertEqual(users.first?.uid, 7)
            }
        }
    }

    func testVerifiedLoginPersistsFreshProfile() async throws {
        let container = try ModelContainer(for: UserInfoEntity.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try await withClient(["/auth/login": .init(body: #"{"code":0}"#),
                              "/user/info": .init(body: #"{"code":0,"info":{"uid":42,"nickname":"新账号","exp":123}}"#)]) { client in
            let user = try await client.loginAndPersistUserInfo(account: "new", password: "test", in: container.mainContext)
            XCTAssertEqual(user.uid, 42)
            let saved = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<UserInfoEntity>()).first)
            XCTAssertEqual(saved.uid, 42)
            XCTAssertEqual(saved.nickname, "新账号")
            XCTAssertEqual(saved.exp, 123)
        }
    }
}

private final class LoginEncodingURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var bytes = [UInt8](repeating: 0, count: 1024)
            while true {
                let count = stream.read(&bytes, maxLength: bytes.count)
                if count <= 0 { break }
                data.append(contentsOf: bytes.prefix(count))
            }
        }
        let body = String(decoding: data, as: UTF8.self)
        let fields = body.split(separator: "&").map { field in
            field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map {
                String($0).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? ""
            }
        }
        XCTAssertEqual(fields, [["account", "用户+test@example.com"], ["password", "a&b+c=d% 空格?#"]])
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"code":0}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class ReleaseFixRegressionTests: XCTestCase {
    func testMarketUsesOfficialStoreOnlyForClubApp() throws {
        func entry(_ package: String?, title: String = "毛怪俱乐部", type: String = "手机程序") throws -> MarketResourceItem {
            var row: [String: Any] = [
                "title": title, "type": type, "version": "2.0.4", "date": "", "author": "",
                "workicon": "", "previewImages": [], "description": "", "tags": [],
                "downloadUrl": "https://example.com/club.apk", "jumplink": "https://example.com/android"
            ]
            row["packname"] = package
            return try JSONDecoder().decode(MarketResourceItem.self, from: JSONSerialization.data(withJSONObject: row))
        }

        let url = try XCTUnwrap(try entry("com.hanser.club", title: "毛怪俱樂部").appStoreURL)
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "apps.apple.com")
        XCTAssertEqual(url.lastPathComponent, "id1629355491")
        XCTAssertEqual(try entry(nil).appStoreURL, url)
        XCTAssertNil(try entry("com.hanser.widget.jianguo").appStoreURL)
        XCTAssertNil(try entry(nil, type: "主题").appStoreURL)
    }

    func testXiamenNearbyShopsDecodesFromFeedKey() throws {
        let data = Data(#"{"shopid":"test","dish_name":"测试店","nearby_shops":["附近店"]}"#.utf8)
        let dish = try JSONDecoder().decode(DishItem.self, from: data)
        XCTAssertEqual(dish.nearbyShops, ["附近店"])
    }

    @MainActor
    func testXiamenPartialLoadCanRetryFailedSection() async throws {
        let data = Data(#"{"shopid":"test","dish_name":"测试店"}"#.utf8)
        let dish = try JSONDecoder().decode(DishItem.self, from: data)
        var categoryCalls = 0
        let client = MockAPIClient(
            dishLoader: { [dish] },
            categoryLoader: {
                categoryCalls += 1
                if categoryCalls == 1 { throw URLError(.notConnectedToInternet) }
                return ["小吃", "店铺"]
            }
        )
        let model = XiamenViewModel()

        await model.loadAll(using: client)
        XCTAssertEqual(model.dishes.map(\.dish_name), ["测试店"])
        XCTAssertNotNil(model.error)
        XCTAssertFalse(model.isLoading)

        await model.loadAll(using: client)
        XCTAssertEqual(model.categories, ["小吃", "店铺"])
        XCTAssertNil(model.error)
        XCTAssertEqual(categoryCalls, 2)
    }

    func testLoginPreservesSpecialCharactersInFormBody() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LoginEncodingURLProtocol.self]
        configuration.httpCookieStorage = nil
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        try await APIClient(session: session).login(account: "用户+test@example.com", password: "a&b+c=d% 空格?#")
    }

    @MainActor
    func testGalleryCanRetryAfterFailureWithoutDuplicatingRequests() async {
        var calls = 0
        let model = GalleryViewModel()
        let client = MockAPIClient(galleryLoader: {
            calls += 1
            if calls == 1 { throw URLError(.notConnectedToInternet) }
            return []
        })
        await model.load(using: client)
        XCTAssertFalse(model.isLoading)
        await model.load(using: client)
        XCTAssertEqual(calls, 2)
        XCTAssertNil(model.error)
        XCTAssertFalse(model.isLoading)
        await model.load(using: client)
        XCTAssertEqual(calls, 2, "A successful appearance must not refetch")
    }

    @MainActor
    func testDownloadNamingAndLegacyRecognition() throws {
        let title = "Regression-\(UUID().uuidString)"
        let artist = "Test Artist"
        let oldMode = AppSettings.downloadNamingMode
        defer { AppSettings.downloadNamingMode = oldMode }
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MGAide Downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let expected = ["\(title) - \(artist).mp3", "\(artist) - \(title).mp3", "\(title).mp3"]
        for (mode, name) in zip(AppSettings.DownloadNamingMode.allCases, expected) {
            XCTAssertEqual(MusicDownloadService.fileName(title: title, artist: artist, extension: "mp3", mode: mode), name)
            let file = directory.appendingPathComponent(name)
            try Data([1]).write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            AppSettings.downloadNamingMode = .songOnly
            XCTAssertEqual(MusicDownloadService.existingDownloadedFileURL(from: "https://example.com/song.mp3", title: title, artist: artist), file)
        }
        let legacy = directory.appendingPathComponent("\(title)-\(artist).mp3")
        try Data([1]).write(to: legacy)
        defer { try? FileManager.default.removeItem(at: legacy) }
        XCTAssertEqual(MusicDownloadService.existingDownloadedFileURL(from: "https://example.com/song.mp3", title: title, artist: artist), legacy)
    }

    @MainActor
    func testMaterialDownloadStateTracksActualFileDeletion() throws {
        let service = MaterialService.shared
        let previousItems = service.items
        let previousDownloads = service.downloadedFiles
        let previousSaved = UserDefaults.standard.object(forKey: "material_downloaded_indices")
        defer {
            service.items = previousItems
            service.downloadedFiles = previousDownloads
            UserDefaults.standard.set(previousSaved, forKey: "material_downloaded_indices")
        }
        let item = MaterialItem(index: 123456, title: "Regression-\(UUID().uuidString)", tips: nil, url: "https://example.com/test.mp3")
        service.items = [item]
        service.downloadedFiles = [item.index]
        service.refreshDownloadedState()
        XCTAssertFalse(service.isDownloaded(item))
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("素材下载", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("\(item.sanitizedFileName).mp3")
        try Data([1]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        service.refreshDownloadedState()
        XCTAssertTrue(service.isDownloaded(item))
        try FileManager.default.removeItem(at: file)
        service.refreshDownloadedState()
        XCTAssertFalse(service.isDownloaded(item))
    }
}

private final class TrackingNotificationCenter: NotificationCenter, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: Set<ObjectIdentifier> = []
    var activeCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return tokens.count
    }
    override func addObserver(forName name: NSNotification.Name?, object: Any?, queue: OperationQueue?, using block: @escaping @Sendable (Notification) -> Void) -> NSObjectProtocol {
        let token = super.addObserver(forName: name, object: object, queue: queue, using: block)
        lock.lock()
        tokens.insert(ObjectIdentifier(token))
        lock.unlock()
        return token
    }
    override func removeObserver(_ observer: Any) {
        lock.lock()
        tokens.remove(ObjectIdentifier(observer as AnyObject))
        lock.unlock()
        super.removeObserver(observer)
    }
}

final class MediaPerformanceRegressionTests: XCTestCase {
    @MainActor
    func testRepeatedPreviewsReleaseAllNotifications() {
        let center = TrackingNotificationCenter()
        var service: MaterialService? = MaterialService(notificationCenter: center)
        let item = MaterialItem(index: 1, title: "Preview", tips: nil, url: "file:///missing-preview.mp3")
        for _ in 0..<20 {
            service?.playPreview(item)
            XCTAssertEqual(center.activeCount, 2)
        }
        service?.stopPreview()
        XCTAssertEqual(center.activeCount, 0)
        XCTAssertNil(service?.previewingURL)
        service?.playPreview(item)
        service = nil
        XCTAssertEqual(center.activeCount, 0, "Deallocation must also release registrations")
    }

    @MainActor
    func testFailedPreviewStopsAndReleasesNotifications() async {
        let center = TrackingNotificationCenter()
        let service = MaterialService(notificationCenter: center)
        defer { service.stopPreview() }
        let stopped = expectation(description: "Failed preview stops")
        let subscription = service.$previewingURL.drop(while: { $0 == nil }).filter { $0 == nil }.prefix(1).sink { _ in stopped.fulfill() }
        service.playPreview(MaterialItem(index: 1, title: "Missing", tips: nil, url: "file:///missing-preview-\(UUID().uuidString).mp3"))
        await fulfillment(of: [stopped], timeout: 5)
        XCTAssertNil(service.previewingURL)
        XCTAssertEqual(center.activeCount, 0)
        withExtendedLifetime(subscription) {}
    }

    func testLockScreenUpdatesAreThrottledButExplicitChangesAreImmediate() {
        var throttle = NowPlayingProgressThrottle()
        let publications = (0..<100).filter { throttle.shouldPublish(at: Double($0) / 10) }
        XCTAssertEqual(publications.count, 10, "100 regular callbacks should produce only 10 lock-screen updates")
        XCTAssertTrue(throttle.shouldPublish(at: 9.95, force: true), "Seeking must bypass throttling")
        XCTAssertFalse(throttle.shouldPublish(at: 10))
        XCTAssertTrue(throttle.shouldPublish(at: 10.96))
    }

    func testGalleryFileExportsAvoidCollisionsAndCleanUp() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = GalleryMediaFileStore(rootDirectory: root.appendingPathComponent("exports", isDirectory: true))
        let source = root.appendingPathComponent("source.mp4")
        FileManager.default.createFile(atPath: source.path, contents: nil)
        let handle = try FileHandle(forWritingTo: source)
        try handle.truncate(atOffset: 64 * 1024 * 1024)
        try handle.close()
        let first = try await store.stageDownloadedFile(source, fileExtension: "mp4")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        let attributes = try FileManager.default.attributesOfItem(atPath: first.path)
        XCTAssertEqual((attributes[.size] as? NSNumber)?.intValue, 64 * 1024 * 1024)
        try Data([1, 2, 3]).write(to: source)
        let second = try await store.stageDownloadedFile(source, fileExtension: "mp4")
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try Data(contentsOf: second), Data([1, 2, 3]))
        await store.remove(first)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.deletingLastPathComponent().path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        await store.remove(second)
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.deletingLastPathComponent().path))
    }
}

final class HomeLoadingRegressionTests: XCTestCase {
	@MainActor
	func testSearchUpdatesWhenPendingLibraryRequestFinishes() async {
		var pending: CheckedContinuation<[MusicItem], Error>?
		let started = expectation(description: "Request started")
		let client = MockAPIClient(liveLoader: {
			try await withCheckedThrowingContinuation {
				pending = $0
				started.fulfill()
			}
		})
		let model = HomeViewModel(apiClient: client)
		model.loadLiveList()
		await fulfillment(of: [started], timeout: 5)
		model.isSearching = true
		model.searchQuery = "迟到"
		model.search()
		XCTAssertTrue(model.searchResults.isEmpty)
		let found = expectation(description: "Search reflects arriving data")
		let subscription = model.$searchResults.filter { !$0.isEmpty }.prefix(1).sink { _ in found.fulfill() }
		pending?.resume(returning: [MusicItem(title: "迟到的活动歌曲", artist: "测试")])
		await fulfillment(of: [found], timeout: 5)
		XCTAssertEqual(model.searchResults.map(\.title), ["迟到的活动歌曲"])
		withExtendedLifetime(subscription) {}
	}

    @MainActor
    func testContentReloadIgnoresLateResultsFromPreviousAddress() async {
        var previousRequest: CheckedContinuation<[MusicItem], Error>?
        let previousStarted = expectation(description: "Original feed request started")
        let client = MockAPIClient(musicLoader: {
            if previousRequest != nil {
                return [MusicItem(title: "New source", artist: "Tester")]
            }
            return try await withCheckedThrowingContinuation {
                previousRequest = $0
                previousStarted.fulfill()
            }
        })
        let model = HomeViewModel(apiClient: client)
        model.loadMusicList()
        await fulfillment(of: [previousStarted], timeout: 2)

        let reloaded = expectation(description: "New feed loaded")
        let stale = expectation(description: "Previous feed cannot overwrite the new feed")
        stale.isInverted = true
        let subscription = model.$musicList.sink {
            if $0.map(\.title) == ["New source"] { reloaded.fulfill() }
            if $0.map(\.title) == ["Previous source"] { stale.fulfill() }
        }
        model.reloadContent()
        await fulfillment(of: [reloaded], timeout: 2)
        previousRequest?.resume(returning: [MusicItem(title: "Previous source", artist: "Tester")])
        await fulfillment(of: [stale], timeout: 0.2)
        XCTAssertEqual(model.musicList.map(\.title), ["New source"])
        withExtendedLifetime(subscription) {}
    }

    func testOfflineAnimationIsBundledAndHasMultipleFrames() throws {
        let asset = try XCTUnwrap(NSDataAsset(name: "NetworkFailure"))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(asset.data as CFData, nil))
        XCTAssertGreaterThan(CGImageSourceGetCount(source), 1)
    }

    @MainActor
    func testConcurrentLoadsKeepSpinnerUntilFinishedAndRetryOnlyFailures() async {
        var musicRequest: CheckedContinuation<[MusicItem], Error>?
        var liveRequest: CheckedContinuation<[MusicItem], Error>?
        var musicCalls = 0
        var liveCalls = 0
        let started = expectation(description: "Both requests started")
        started.expectedFulfillmentCount = 2
        let client = MockAPIClient(musicLoader: {
            musicCalls += 1
            return try await withCheckedThrowingContinuation {
                musicRequest = $0
                started.fulfill()
            }
        }, liveLoader: {
            liveCalls += 1
            if liveCalls > 1 { return [MusicItem(title: "Recovered", artist: "Tester")] }
            return try await withCheckedThrowingContinuation {
                liveRequest = $0
                started.fulfill()
            }
        })
        let model = HomeViewModel(apiClient: client)
        model.loadMusicList()
        model.loadLiveList()
        model.loadMusicList() // An appearance/retry must not duplicate an active request.
        await fulfillment(of: [started], timeout: 2)
        XCTAssertTrue(model.isLoading)
        XCTAssertEqual(musicCalls, 1)

        let musicFinished = expectation(description: "Music loaded")
        let musicSubscription = model.$musicList.dropFirst().sink { _ in musicFinished.fulfill() }
        musicRequest?.resume(returning: [MusicItem(title: "Cached success", artist: "Tester")])
        await fulfillment(of: [musicFinished], timeout: 2)
        XCTAssertTrue(model.isLoading, "Live request is still pending")

        let finished = expectation(description: "All requests finished")
        let loadingSubscription = model.$isLoading.filter { !$0 }.prefix(1).sink { _ in finished.fulfill() }
        liveRequest?.resume(throwing: URLError(.notConnectedToInternet))
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertNotNil(model.error)
        XCTAssertEqual(model.musicList.count, 1)

        let recovered = expectation(description: "Retry completed")
        let retrySubscription = model.$liveList.dropFirst().sink { _ in recovered.fulfill() }
        model.retryLoading()
        await fulfillment(of: [recovered], timeout: 2)
        XCTAssertNil(model.error)
        XCTAssertFalse(model.isLoading)
        XCTAssertEqual(musicCalls, 1)
        XCTAssertEqual(liveCalls, 2)
        withExtendedLifetime((musicSubscription, loadingSubscription, retrySubscription)) {}
    }
}

final class PlaybackRegressionTests: XCTestCase {
    @MainActor
    func testLateDurationFromPreviousSongIsIgnored() async {
        var requests: [CheckedContinuation<CMTime, Error>] = []
        let firstStarted = expectation(description: "First duration started")
        let secondStarted = expectation(description: "Second duration started")
        let service = AVAudioPlayerService(durationLoader: { _ in
            try await withCheckedThrowingContinuation {
                requests.append($0)
                if requests.count == 1 { firstStarted.fulfill() }
                else { secondStarted.fulfill() }
            }
        })
        defer { service.stop() }
        var publishedDurations: [Double] = []
        let currentPublished = expectation(description: "Current duration published")
        let stalePublished = expectation(description: "Old duration must not publish")
        stalePublished.isInverted = true
        service.onProgress = { _, duration in
            publishedDurations.append(duration)
            if duration == 222 { currentPublished.fulfill() }
            if duration == 111 { stalePublished.fulfill() }
        }
        service.play(url: URL(fileURLWithPath: "/missing-first.wav"))
        await fulfillment(of: [firstStarted], timeout: 2)
        service.play(url: URL(fileURLWithPath: "/missing-second.wav"))
        await fulfillment(of: [secondStarted], timeout: 2)
        requests[0].resume(returning: CMTime(seconds: 111, preferredTimescale: 600))
        requests[1].resume(returning: CMTime(seconds: 222, preferredTimescale: 600))
        await fulfillment(of: [currentPublished], timeout: 2)
        await fulfillment(of: [stalePublished], timeout: 0.2)
        XCTAssertFalse(publishedDurations.contains(111))
    }

    @MainActor
    func testDisablingStatisticsDuringPlaybackStopsRecordsAndTime() async throws {
        let defaults = UserDefaults.standard
        let oldSetting = defaults.object(forKey: "mgaide.listeningStatsEnabled")
        let oldHistory = defaults.object(forKey: "listening_time_history")
        let service = ListeningTimeService.shared
        defer {
            service.stopTracking()
            defaults.set(oldSetting, forKey: "mgaide.listeningStatsEnabled")
            defaults.set(oldHistory, forKey: "listening_time_history")
        }
        AppSettings.listeningStatsEnabled = true
        service.startTracking()
        AppSettings.listeningStatsEnabled = false
        let initialCount = service.playbackRecords.count
        let initialSeconds = service.totalSeconds
        service.recordPlayback(MusicItem(title: "Disabled recording", artist: "Tester"))
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertEqual(service.playbackRecords.count, initialCount)
        XCTAssertEqual(service.totalSeconds, initialSeconds)

        let resumed = expectation(description: "Statistics resume during the same song")
        let subscription = service.$totalSeconds.dropFirst().sink { _ in resumed.fulfill() }
        AppSettings.listeningStatsEnabled = true
        await fulfillment(of: [resumed], timeout: 2)
        XCTAssertGreaterThan(service.totalSeconds, initialSeconds)
        withExtendedLifetime(subscription) {}
    }
}

final class IPadLayoutTests: XCTestCase {
    // MineView starts an asynchronous profile request. Keep its in-memory store alive
    // after the snapshot window closes, just as the app's scene retains its container.
    @MainActor private static var profileContainer: ModelContainer?
    func testWindowSizeControlsLayoutInsteadOfDeviceType() {
        XCTAssertTrue(AdaptiveLayout.usesSplitPlayer(CGSize(width: 834, height: 1194)))
        XCTAssertTrue(AdaptiveLayout.usesSplitPlayer(CGSize(width: 1194, height: 834)))
        XCTAssertFalse(AdaptiveLayout.usesSplitPlayer(CGSize(width: 507, height: 834)))
        XCTAssertFalse(AdaptiveLayout.usesSplitPlayer(CGSize(width: 900, height: 450)))
        XCTAssertEqual(AdaptiveLayout.columns(for: 507).count, 1)
        XCTAssertEqual(AdaptiveLayout.columns(for: 1000).count, 2)
        let artwork = AdaptiveLayout.playerArtworkSize(CGSize(width: 834, height: 600), showsSidePanel: true)
        XCTAssertLessThanOrEqual(artwork + 380, 600)
    }

    @MainActor
    func testPlayerAndToolsAtTabletWindowSizes() async throws {
        let song = MusicItem(title: "iPad 播放器布局验证", artist: "MGAide")
        for size in [CGSize(width: 834, height: 1194), CGSize(width: 1194, height: 834),
                     CGSize(width: 507, height: 834), CGSize(width: 700, height: 450)] {
            let player = FullScreenPlayerView(song: song, isPlaying: false, currentTime: 30, duration: 180,
                lyrics: LRCParser.parse(content: "[00:00.00]跟随音乐的方向\n[00:20.00]在更大的屏幕上\n[00:30.00]看见每一句歌词\n[00:40.00]让旋律轻轻流淌"),
                currentLyricIndex: 2, onPlayPause: {}, onNext: {}, onPrevious: {}, onSeek: { _ in },
                playbackModeIconName: "repeat", onTogglePlaybackMode: {}, onClose: {}, playlist: [song],
                onSelectPlaylistItem: { _ in }, onMovePlaylistItem: { _, _ in }, onSelectPlaybackMode: { _ in })
            try await capture(player.modelContainer(for: FavoriteMusicEntity.self, inMemory: true),
                              size: size, name: "player-\(Int(size.width))x\(Int(size.height))")
        }
        try await capture(ToolsView().environmentObject(AppModel(apiClient: MockAPIClient())), size: CGSize(width: 1194, height: 834), name: "tools-landscape")
        let profileContainer = try ModelContainer(for: UserInfoEntity.self, BusinessCardProfileEntity.self, FavoriteMusicEntity.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        Self.profileContainer = profileContainer
        try await capture(NavigationStack { MineView(isLogin: .constant(false), showCardChange: .constant(false)) }
            .environmentObject(AppModel(apiClient: MockAPIClient()))
            .modelContainer(profileContainer),
            size: CGSize(width: 834, height: 1194), name: "mine-portrait")
    }

    @MainActor
    func testContentSourceSettingsAtPhoneAndTabletWindowSizes() async throws {
        let settings = NavigationStack { SettingsContentSourceView() }
            .environment(\.locale, Locale(identifier: "zh-Hans"))
        try await capture(settings, size: CGSize(width: 402, height: 874), name: "content-source-iphone")
        try await capture(settings, size: CGSize(width: 1194, height: 834), name: "content-source-ipad")
    }

    @MainActor
    private func capture<V: View>(_ view: V, size: CGSize, name: String) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        let host = UIHostingController(rootView: view.frame(width: size.width, height: size.height))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            host.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
        }
        XCTAssertEqual(image.size, size)
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

final class KaraokeLyricsTests: XCTestCase {
    func testEnhancedTimingAndExplicitEndPreserveText() throws {
        let line = try XCTUnwrap(LRCParser.parse(content:
            "[00:01.00]<00:01.00>你<00:01.50>好 <00:02.50>world<00:04.00>").first)
        XCTAssertEqual(line.text, "你好 world")
        XCTAssertEqual(line.words.map(\.text).joined(), line.text)
        XCTAssertTrue(line.hasPreciseTiming)
        XCTAssertEqual(line.words.first?.startTime, 1)
        XCTAssertEqual(line.words.last?.endTime, 4)
        XCTAssertEqual(line.words[0].progress(at: 1.25), 0.5, accuracy: 0.001)
    }

    func testOrdinaryLyricsUseBoundedEstimatedCharacterTimes() throws {
        let lines = LRCParser.parse(content: "[00:01.0]你👨‍👩‍👧‍👦 é\n[00:03.0]下一句")
        let line = try XCTUnwrap(lines.first)
        XCTAssertFalse(line.hasPreciseTiming)
        XCTAssertEqual(line.words.count, 4)
        XCTAssertEqual(line.words.map(\.text).joined(), line.text)
        XCTAssertLessThanOrEqual(try XCTUnwrap(line.words.last).endTime, 3)
        XCTAssertEqual(line.words.first?.progress(at: 0), 0)
        XCTAssertEqual(line.words.last?.progress(at: 100), 1)
        XCTAssertEqual(line.words.first?.progress(at: .nan), 0)
    }

    func testOffsetTranslationAndRepeatedLineTimestamps() throws {
        let lines = LRCParser.parse(content:
            "[offset:500]\n[00:01.00][00:05.00]<00:01.00>Hello<00:02.00>\n[00:01.00]你好")
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].translationText, "你好")
        XCTAssertEqual(lines[0].timeInSeconds, 1.5)
        XCTAssertEqual(lines[0].words.first?.startTime, 1.5)
        XCTAssertEqual(lines[1].words.first?.startTime, 5.5)
        XCTAssertEqual(lines[1].words.last?.endTime, 6.5)
    }

    func testInvalidWordTimesFallBackAndSeekingUsesBinaryLookup() {
        let lines = LRCParser.parse(content:
            "[00:01.00]<00:02.00>A<00:01.00>B\n[00:03.00]C\n[00:05.00]D")
        XCTAssertEqual(lines[0].text, "AB")
        XCTAssertFalse(lines[0].hasPreciseTiming)
        XCTAssertEqual(LRCParser.currentLineIndex(at: 0, in: lines), -1)
        XCTAssertEqual(LRCParser.currentLineIndex(at: 5, in: lines), 2)
        XCTAssertEqual(LRCParser.currentLineIndex(at: 1.2, in: lines), 0)
        XCTAssertEqual(LRCParser.currentLineIndex(at: .nan, in: lines), -1)
    }

    @MainActor
    func testRendererHighlightsWithoutChangingMultilineLayout() throws {
        guard #available(iOS 18.0, *) else {
            throw XCTSkip("TextRenderer requires iOS 18; iOS 17 uses attributed lyric text.")
        }
        let line = try XCTUnwrap(LRCParser.parse(content:
            "[00:01.00]<00:01.00>逐字歌词 <00:02.50>SwiftUI<00:04.00> 保持自然换行<00:06.00>").first)
        func render(_ time: Double) throws -> UIImage {
            let view = KaraokeTextRenderer.text(for: line)
                .font(.system(size: 32, weight: .heavy))
                .foregroundStyle(.white)
                .textRenderer(KaraokeTextRenderer(time: time))
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 240, alignment: .leading)
                .padding(20)
                .background(.black)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            return try XCTUnwrap(renderer.uiImage)
        }
        let before = try render(0)
        let during = try render(3)
        let after = try render(10)
        XCTAssertEqual(before.size, during.size)
        XCTAssertEqual(during.size, after.size)
        XCTAssertNotEqual(before.pngData(), during.pngData())
        XCTAssertNotEqual(during.pngData(), after.pngData())
        let attachment = XCTAttachment(image: during)
        attachment.name = "逐字歌词-换行渲染"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

final class MusicItemSortToolTests: XCTestCase {
    private let items: [MusicItem] = [
        MusicItem(index: 3, title: "Charlie", artist: "Tester", date: "2023.6.1", year: "2023"),
        MusicItem(index: 1, title: "alpha", artist: "Tester", date: "2024.1.20", year: "2024"),
        MusicItem(index: 4, title: "bravo", artist: "Tester", date: "2024.3.5", year: "2024"),
        MusicItem(index: 2, title: "Delta", artist: "Tester", date: "2022.12.31", year: "2022")
    ]

    func testYearAndDateNewestFirst() {
        let result = MusicItemSortTool.sortByYearAndDateNewestFirst(items)
        XCTAssertEqual(result.map(\.title), ["bravo", "alpha", "Charlie", "Delta"])
    }

    func testYearAndDateOldestFirst() {
        let result = MusicItemSortTool.sortByYearAndDateOldestFirst(items)
        XCTAssertEqual(result.map(\.title), ["Delta", "Charlie", "alpha", "bravo"])
    }

    func testIndexDescending() {
        let result = MusicItemSortTool.sortByIndexDescending(items)
        XCTAssertEqual(result.map(\.index), [4, 3, 2, 1])
    }

    func testIndexAscending() {
        let result = MusicItemSortTool.sortByIndexAscending(items)
        XCTAssertEqual(result.map(\.index), [1, 2, 3, 4])
    }

    func testTitleAZ() {
        let result = MusicItemSortTool.sortByTitleAZ(items)
        XCTAssertEqual(result.map(\.title), ["alpha", "bravo", "Charlie", "Delta"])
    }

    func testTitleZA() {
        let result = MusicItemSortTool.sortByTitleZA(items)
        XCTAssertEqual(result.map(\.title), ["Delta", "Charlie", "bravo", "alpha"])
    }

    func testRandomPick15ReturnsAtMost15Items() {
        let largeItems = (1...30).map {
            MusicItem(index: $0, title: "Song\($0)", artist: "Tester", date: "2024.1.\($0 % 28 + 1)", year: "2024")
        }

        let result = MusicItemSortTool.randomPick15(largeItems)
        XCTAssertEqual(result.count, 15)
    }

    func testRandomPick15HasNoDuplicatesById() {
        let largeItems = (1...30).map {
            MusicItem(index: $0, title: "Song\($0)", artist: "Tester", date: "2024.1.\($0 % 28 + 1)", year: "2024")
        }

        let result = MusicItemSortTool.randomPick15(largeItems)
        XCTAssertEqual(Set(result.map(\.id)).count, result.count)
    }
}


final class ExchangeHistoryDeletionTests: XCTestCase {
    @MainActor
    func testHistoryAppearance() async throws {
        let container = try ModelContainer(for: ExchangedCardEntity.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        for index in 0..<5 {
            let card = IdentityCard(id: "1000\(index)", name: ["毛怪", "在厦门遇见你", "海边散步的人", "小岛", "一位名字很长很长的朋友"][index],
                avatar: "", signature: "很高兴遇见你", exchangeDate: 1700000000000 + Int64(index / 3) * 86400000,
                cardStyle: index % 3, backgroundGradient: nil, backgroundImageUrl: nil, message: "下次见面，一起去看海。",
                contact: nil, contactType: nil, residence: "厦门", exchangeCity: index < 3 ? "厦门 · 思明" : "泉州",
                exchangeLatitude: nil, exchangeLongitude: nil, webCardId: nil)
            container.mainContext.insert(ExchangedCardEntity(from: card))
        }
        try container.mainContext.save()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        for (name, size, style) in [
            ("history-light", CGSize(width: 393, height: 852), UIUserInterfaceStyle.light),
            ("history-dark", CGSize(width: 393, height: 852), UIUserInterfaceStyle.dark),
            ("history-wide", CGSize(width: 1024, height: 768), UIUserInterfaceStyle.light)
        ] {
            window.frame = CGRect(origin: .zero, size: size)
            window.overrideUserInterfaceStyle = style
            let host = UIHostingController(rootView: ExchangeHistoryView().modelContainer(container))
            window.rootViewController = host
            window.isHidden = false
            host.view.frame = window.bounds
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(500))
            let image = UIGraphicsImageRenderer(size: size).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testDeletingVisibleGroupsAndLastCard() async throws {
        let container = try ModelContainer(for: ExchangedCardEntity.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let records = try (0..<3).map { index in
            let data = Data("{\"id\":\"\(index)\",\"name\":\"名片\(index)\",\"avatar\":\"\",\"signature\":\"签名\",\"exchangeDate\":\(1700000000000 + index * 86400000),\"exchangeCity\":\"厦门\",\"message\":\"留言\"}".utf8)
            let entity = ExchangedCardEntity(from: try JSONDecoder().decode(IdentityCard.self, from: data))
            context.insert(entity)
            return entity
        }
        try context.save()
        let snapshot = ExchangedCardSnapshot(records[0])
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: ExchangeHistoryView().modelContainer(container))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))

        // Remove a whole visible section, then clear the remaining sections.
        context.delete(records[0])
        try context.save()
        try await Task.sleep(for: .milliseconds(300))
        host.view.layoutIfNeeded()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ExchangedCardEntity>()), 2)
        for record in records.dropFirst() { context.delete(record) }
        try context.save()
        try await Task.sleep(for: .milliseconds(300))
        host.view.layoutIfNeeded()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ExchangedCardEntity>()), 0)

        // A card retained by a disappearing view still renders after deletion.
        XCTAssertEqual(snapshot.name, "名片0")
        XCTAssertEqual(snapshot.message, "留言")
        XCTAssertEqual(snapshot.exchangeCity, "厦门")
        let renderer = ImageRenderer(content: ExchangeCardView(card: snapshot).frame(width: 180))
        XCTAssertNotNil(renderer.uiImage)
        let detail = UIHostingController(rootView: ExchangedCardDetailSheet(card: snapshot))
        window.rootViewController = detail
        detail.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(400))
        detail.view.layoutIfNeeded()
    }
}

final class RadarChatProtocolTests: XCTestCase {
    func testAndroidWirePreservesEmptyNameUnicodeAndBodySeparators() {
        let parsed = RadarChatWire.parse(Data("MGAIDE_CHAT|android-peer||你好🙂|后半段\n".utf8))
        XCTAssertEqual(parsed?.0, "android-peer")
        XCTAssertEqual(parsed?.1, "")
        XCTAssertEqual(parsed?.2, "你好🙂|后半段")
        XCTAssertNil(RadarChatWire.parse(Data("MGAIDE_CHAT||name|body".utf8)))
        XCTAssertEqual(RadarChatWire.field("name|injected\r\nline"), "name injected  line")
    }

    func testShortAndEmptyAndroidFilesAreStoredWithoutLosingBytes() throws {
        for bytes in [Data(), Data([0, 255, 10, 13, 124, 128]), Data(repeating: 65, count: 20_000)] {
            let name = Data("中文附件.bin".utf8).base64EncodedString()
            let stored = try RadarMedia.materialize("[file:\(bytes.base64EncodedString()):\(name)]")
            let parts = try XCTUnwrap(RadarMedia.parts(stored))
            let url = try XCTUnwrap(RadarMedia.local(parts[1]))
            defer { try? FileManager.default.removeItem(at: url) }
            XCTAssertEqual(try Data(contentsOf: url), bytes)
            XCTAssertEqual(parts[2], name)
            XCTAssertEqual(try RadarMedia.materialize(stored), stored)
        }
        XCTAssertNil(RadarMedia.local("../radar-chat.json"))
        XCTAssertThrowsError(try RadarMedia.materialize("[img:not valid base64]"))
    }
}

final class RadarChatTransportTests: XCTestCase {
    @MainActor
    func testFragmentedAndroidMessageAndBinaryUpload() async throws {
        let chat = RadarChat()
        let textPeer = UUID().uuidString, filePeer = UUID().uuidString
        let received = expectation(description: "Both Android-compatible messages received")
        received.expectedFulfillmentCount = 2
        let reply = expectation(description: "HTTP file receipt")
        let fileBytes = Data((0..<30_000).map { UInt8($0 % 256) })
        let imageBytes = Data(repeating: 42, count: 12_000)
        var receivedFiles: [URL] = []
        chat.onMessageReceived = { uid, message in
            guard uid == textPeer || uid == filePeer else { return }
            do {
                let parts = try XCTUnwrap(RadarMedia.parts(message.text))
                let file = try XCTUnwrap(RadarMedia.local(parts[1]))
                receivedFiles.append(file)
                XCTAssertEqual(try Data(contentsOf: file), uid == textPeer ? imageBytes : fileBytes)
                XCTAssertEqual(message.fromName, "安卓🙂")
            } catch { XCTFail("Invalid attachment: \(error)") }
            received.fulfill()
        }
        chat.start(uid: UUID().uuidString, name: "测试")
        defer {
            chat.stop()
            receivedFiles.forEach { try? FileManager.default.removeItem(at: $0) }
        }
        let name64 = Data("中文.txt".utf8).base64EncodedString()
        let sender64 = Data("安卓🙂".utf8).base64EncodedString()
        let wire = Data("MGAIDE_CHAT|\(textPeer)|安卓🙂|[img:\(imageBytes.base64EncodedString())]\n".utf8)
        let header = Data("POST /file HTTP/1.1\r\nX-Mgaide-Uid: \(filePeer)\r\nX-Mgaide-Name: \(sender64)\r\nX-Mgaide-File-Name: \(name64)\r\nContent-Length: \(fileBytes.count)\r\n\r\n".utf8)
        let first = fragmentedClient(wire, response: nil)
        let second = fragmentedClient(header + fileBytes, response: reply)
        defer { first.cancel(); second.cancel() }
        await fulfillment(of: [received, reply], timeout: 15)
    }

    private func fragmentedClient(_ bytes: Data, response: XCTestExpectation?) -> NWConnection {
        let client = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: RadarChat.port)!, using: .tcp)
        let queue = DispatchQueue(label: "radar.test.client")
        func write(_ offset: Int) {
            let end = min(bytes.count, offset + (offset < 100 ? 1 : 997))
            client.send(content: bytes.subdata(in: offset..<end), completion: .contentProcessed { error in
                if let error { XCTFail("TCP send failed: \(error)"); return }
                if end < bytes.count { write(end) }
                else if let response {
                    client.receive(minimumIncompleteLength: 16, maximumLength: 4096) { data, _, _, error in
                        XCTAssertNil(error)
                        XCTAssertTrue(String(decoding: data ?? Data(), as: UTF8.self).hasPrefix("HTTP/1.1 200"))
                        response.fulfill()
                    }
                }
            })
        }
        client.stateUpdateHandler = { state in
            if case .ready = state { write(0) }
            if case .failed(let error) = state { XCTFail("TCP connect failed: \(error)") }
        }
        client.start(queue: queue)
        return client
    }
}

final class RadarDiscoveryTests: XCTestCase {
    func testAndroidBonjourNameEncodingAndUDPFields() {
        let name = "毛怪 + 100%🙂"
        XCTAssertEqual(NsdRadarChannel.decodeTXT(NsdRadarChannel.encodeTXT(name)), name)
        XCTAssertEqual(NsdRadarChannel.decodeTXT("hello+world%2B"), "hello world+")
        let bounded = NsdRadarChannel.encodeTXT(String(repeating: "毛", count: 100))
        XCTAssertLessThanOrEqual(bounded.utf8.count, 240)
        XCTAssertNotNil(bounded.removingPercentEncoding)
        let peer = UdpRadarChannel.parse("MGAIDE_RADAR_V1|31944||1|||你好")
        XCTAssertEqual(peer?.uid, "31944")
        XCTAssertEqual(peer?.name, "")
        XCTAssertEqual(peer?.admin, true)
        XCTAssertNil(UdpRadarChannel.parse("MGAIDE_RADAR_V1||name|1"))
    }

    func testResolvedPeerReceivesRepeatedUnicastHeartbeats() async throws {
        let ready = expectation(description: "Android UDP endpoint listening")
        let heartbeats = expectation(description: "Immediate and periodic unicast presence")
        heartbeats.expectedFulfillmentCount = 2
        let incoming = expectation(description: "Peer datagram received")
        let queue = DispatchQueue(label: "radar.discovery.test")
        let endpoint = try NWListener(using: .udp, on: .any)
        endpoint.stateUpdateHandler = { state in
            if case .ready = state { ready.fulfill() }
            if case .failed(let error) = state { XCTFail(error.localizedDescription) }
        }
        endpoint.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receiveMessage { data, _, _, error in
                XCTAssertNil(error)
                let peer = UdpRadarChannel.parse(String(decoding: data ?? Data(), as: UTF8.self))
                XCTAssertEqual(peer?.uid, "ios-test")
                XCTAssertEqual(peer?.name, "毛怪🙂")
                heartbeats.fulfill()
                connection.cancel()
            }
        }
        endpoint.start(queue: queue)
        defer { endpoint.cancel() }
        await fulfillment(of: [ready], timeout: 5)
        let port = try XCTUnwrap(endpoint.port)
        let channel = UdpRadarChannel(peerPort: port.rawValue)
        channel.onDeviceDiscovered = { uid, name, host, _, _ in
            XCTAssertEqual(uid, "android-test")
            XCTAssertEqual(name, "安卓")
            XCTAssertFalse(host.isEmpty)
            incoming.fulfill()
        }
        // Wait for the receiving socket before sending UDP, which has no delivery retry.
        let receiving = expectation(description: "iOS UDP listener ready")
        channel.onStateChanged = { state in
            if state == .ready { receiving.fulfill() }
        }
        receiving.assertForOverFulfill = false
        channel.start(uid: "ios-test", name: "毛怪🙂", isAdmin: false)
        channel.updatePeer(uid: "android-test", host: "127.0.0.1")
        defer { channel.stop() }
        let sender = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UdpRadarChannel.port)!, using: .udp)
        sender.start(queue: queue)
        defer { sender.cancel() }
        await fulfillment(of: [receiving], timeout: 5)
        sender.send(content: Data("MGAIDE_RADAR_V1|android-test|安卓|0".utf8), completion: .contentProcessed { error in XCTAssertNil(error) })
        await fulfillment(of: [heartbeats, incoming], timeout: 8)
    }
}


final class AudioBlockingIntegrationTests: XCTestCase {
    @MainActor
    func testLibrariesSearchAndQueueRestoreAfterUnblockingAndSorting() async {
        let suite = "AudioBlockingIntegrationTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AudioBlockSettings(defaults: defaults)
        let first = MusicItem(index: 1, title: "歌曲 A", artist: "Singer")
        let second = MusicItem(index: 2, title: "歌曲 B", artist: "Other")
        let third = MusicItem(index: 3, title: "歌曲 C", artist: "Third")
        let client = MockAPIClient(musicLoader: { [first, second, third] },
                                   liveLoader: { [first] }, sliceLoader: { [first] })
        let model = HomeViewModel(apiClient: client, blockSettings: settings)
        let loaded = expectation(description: "All three libraries loaded")
        let subscription = model.$isLoading.dropFirst().filter { !$0 }.prefix(1).sink { _ in loaded.fulfill() }
        model.loadMissingLists()
        await fulfillment(of: [loaded], timeout: 5)
        model.isSearching = true
        model.searchQuery = "歌曲"
        model.search()
        XCTAssertEqual(model.searchResults.count, 3)
        let singer = ArtistGroup.groups(from: ["SINGER"])[0]
        settings.block(singer)
        XCTAssertEqual(model.musicList.map(\.id), [second.id, third.id])
        XCTAssertTrue(model.liveList.isEmpty)
        XCTAssertTrue(model.sliceList.isEmpty)
        XCTAssertEqual(model.searchResults.count, 2)
        XCTAssertEqual(model.playlist.map(\.id), [second.id, third.id])
        model.playMusic(first, in: [first])
        XCTAssertNil(model.currentSong, "A stale row must not bypass the block")
        model.reorderList(.music, items: [third, second])
        model.movePlaylistItems(from: IndexSet(integer: 0), to: 2)
        settings.unblock(singer)
        XCTAssertEqual(model.musicList.map(\.id), [first.id, third.id, second.id])
        XCTAssertEqual(model.playlist.map(\.id), [first.id, third.id, second.id])
        XCTAssertEqual(model.liveList.map(\.id), [first.id])
        XCTAssertEqual(model.sliceList.map(\.id), [first.id])
        XCTAssertEqual(model.searchResults.count, 3)
        withExtendedLifetime(subscription) {}
    }

    @MainActor
    func testCompletelyBlockedLibraryDoesNotReloadAndCanRestoreOffline() async {
        let suite = "AudioBlockingIntegrationTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AudioBlockSettings(defaults: defaults)
        settings.setBlockAccompaniment(true)
        let song = MusicItem(title: "歌曲伴奏", artist: "Hanser")
        var calls = 0
        let client = MockAPIClient(musicLoader: { calls += 1; return [song] })
        let model = HomeViewModel(apiClient: client, blockSettings: settings)
        let loaded = expectation(description: "Hidden library loaded")
        let subscription = model.$isLoading.dropFirst().filter { !$0 }.prefix(1).sink { _ in loaded.fulfill() }
        model.loadMissingLists()
        await fulfillment(of: [loaded], timeout: 5)
        XCTAssertTrue(model.musicList.isEmpty)
        model.loadMissingLists()
        await Task.yield()
        XCTAssertEqual(calls, 1)
        settings.setBlockAccompaniment(false)
        XCTAssertEqual(model.musicList.map(\.id), [song.id])
        XCTAssertEqual(model.playlist.map(\.id), [song.id])
        XCTAssertEqual(calls, 1)
        withExtendedLifetime(subscription) {}
    }

    @MainActor
    func testAlternateAudioPlayerFiltersAndRestoresItsLibrary() async {
        let suite = "AudioBlockingIntegrationTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AudioBlockSettings(defaults: defaults)
        let song = MusicItem(title: "歌曲", artist: "Singer")
        let model = AudioHomeViewModel(blockSettings: settings)
        await model.load(using: MockAPIClient(musicLoader: { [song] }))
        settings.block(ArtistGroup.groups(from: ["singer"])[0])
        XCTAssertTrue(model.musicItems.isEmpty)
        model.play(item: song)
        XCTAssertNil(model.currentItem)
        settings.unblock(ArtistGroup.groups(from: ["SINGER"])[0])
        XCTAssertEqual(model.musicItems.map(\.id), [song.id])
    }

    func testOldListeningRecordsRemainDecodableWithoutTags() throws {
        let data = Data(#"{"title":"歌曲","artist":"Singer","cover":"","url":"","timestamp":123}"#.utf8)
        let record = try JSONDecoder().decode(PlaybackRecord.self, from: data)
        XCTAssertNil(record.tag)
        XCTAssertEqual(record.title, "歌曲")
    }
}


final class AlbumPlaybackIntegrationTests: XCTestCase {
    @MainActor
    func testAlbumLoadIsDeduplicatedAndUpdatesActiveSearch() async throws {
        let album = try albumFixture()
        var request: CheckedContinuation<[AlbumData], Error>?
        var calls = 0
        let started = expectation(description: "Album request starts")
        let client = MockAPIClient(albumLoader: {
            calls += 1
            return try await withCheckedThrowingContinuation { request = $0; started.fulfill() }
        })
        let model = HomeViewModel(apiClient: client)
        model.isSearching = true
        model.searchQuery = "测试专辑"
        model.loadAlbums()
        model.loadAlbums()
        await fulfillment(of: [started], timeout: 5)
        XCTAssertEqual(calls, 1)
        XCTAssertFalse(model.isLoading, "Album loading must not block the main libraries")
        let loaded = expectation(description: "Album request finishes")
        let subscription = model.$isLoadingAlbums.filter { !$0 }.prefix(1).sink { _ in loaded.fulfill() }
        request?.resume(returning: [album])
        await fulfillment(of: [loaded], timeout: 5)
        XCTAssertEqual(model.albumSearchResults.map(\.id), [album.id])
        model.loadAlbums()
        await Task.yield()
        XCTAssertEqual(calls, 1)
        withExtendedLifetime(subscription) {}
    }

    @MainActor
    func testAlbumFailureCanRetryAndSuccessfulEmptyFeedDoesNotReload() async {
        var calls = 0
        let client = MockAPIClient(albumLoader: {
            calls += 1
            if calls == 1 { throw URLError(.notConnectedToInternet) }
            return []
        })
        let model = HomeViewModel(apiClient: client)
        let failed = expectation(description: "Album failure is reported")
        let failedSubscription = model.$isLoadingAlbums.dropFirst().filter { !$0 }.prefix(1).sink { _ in failed.fulfill() }
        model.loadAlbums()
        await fulfillment(of: [failed], timeout: 5)
        XCTAssertNotNil(model.albumError)
        XCTAssertNil(model.error)
        let retried = expectation(description: "Album retry completes")
        let retrySubscription = model.$isLoadingAlbums.dropFirst().filter { !$0 }.prefix(1).sink { _ in retried.fulfill() }
        model.loadAlbums()
        await fulfillment(of: [retried], timeout: 5)
        XCTAssertNil(model.albumError)
        model.loadAlbums()
        await Task.yield()
        XCTAssertEqual(calls, 2)
        withExtendedLifetime((failedSubscription, retrySubscription)) {}
    }

    @MainActor
    func testAlbumPlaybackUsesFilteredOrderedQueueAndExistingControls() async throws {
        let suite = "AlbumPlaybackIntegrationTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AudioBlockSettings(defaults: defaults)
        settings.setBlockAccompaniment(true)
        let player = AlbumAudioPlayerMock()
        let model = HomeViewModel(blockSettings: settings, audioService: player)
        let oldMode = UserDefaults.standard.string(forKey: "home.playback.mode")
        let oldStats = AppSettings.listeningStatsEnabled
        AppSettings.listeningStatsEnabled = false
        defer {
            AppSettings.listeningStatsEnabled = oldStats
            if let oldMode { UserDefaults.standard.set(oldMode, forKey: "home.playback.mode") }
            else { UserDefaults.standard.removeObject(forKey: "home.playback.mode") }
        }
        model.setPlaybackMode(.repeatAll)
        let album = try albumFixture()
        model.playAlbum(album)
        XCTAssertEqual(model.playlist.map(\.title), ["第一首", "第二首"])
        XCTAssertEqual(player.played.last?.lastPathComponent, "1.mp3")
        model.playNext()
        XCTAssertEqual(player.played.last?.lastPathComponent, "2.mp3")
        model.playNext()
        XCTAssertEqual(player.played.last?.lastPathComponent, "1.mp3")
        model.playPrevious()
        XCTAssertEqual(player.played.last?.lastPathComponent, "2.mp3")
        model.playAlbum(album, startingAt: album.songs[1])
        XCTAssertEqual(player.played.count, 4, "A blocked track must not enter through a stale album row")
        settings.setBlockAccompaniment(false)
        model.playAlbum(album, startingAt: album.songs[1])
        XCTAssertEqual(player.played.last?.lastPathComponent, "backing.mp3")
        XCTAssertEqual(model.playlist.count, 3)
    }

    private func albumFixture() throws -> AlbumData {
        let json = #"""
        [{"albumname":"测试专辑","cover":"https://test.invalid/cover.jpg","songs":[
          {"title":"第一首","artist":"Hanser","url":"https://test.invalid/1.mp3","bvId":"BVsame"},
          {"title":"伴奏","artist":"Hanser","url":"https://test.invalid/backing.mp3"},
          {"title":"第二首","artist":"Hanser","url":"https://test.invalid/2.mp3","bvId":"BVsame"}]}]
        """#
        return try XCTUnwrap(AlbumData.decodeFeed(from: Data(json.utf8)).first)
    }
}

private final class AlbumAudioPlayerMock: AudioPlayerServiceProtocol {
    var onStateChange: ((Bool) -> Void)?
    var onProgress: ((Double, Double) -> Void)?
    var onItemDidFinish: (() -> Void)?
    var played: [URL] = []
    func addObserver(onStateChange: ((Bool) -> Void)?, onProgress: ((Double, Double) -> Void)?, onItemDidFinish: (() -> Void)?) -> UUID {
        self.onStateChange = onStateChange
        self.onProgress = onProgress
        self.onItemDidFinish = onItemDidFinish
        return UUID()
    }
    func removeObserver(_ id: UUID) {}
    func play(url: URL) { played.append(url) }
    func pause() {}
    func resume() {}
    func seek(to seconds: Double) {}
    func stop() {}
    func updateNowPlaying(title: String, artist: String, duration: Double, artworkURL: URL?) {}
}
