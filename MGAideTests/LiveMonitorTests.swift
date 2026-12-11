import XCTest
@testable import MGAide

final class LiveMonitorTests: XCTestCase {
    private var directories: [URL] = []

    override func tearDownWithError() throws {
        for directory in directories { try FileManager.default.removeItem(at: directory) }
        directories = []
    }

    func testUIDValidationRejectsRoomLinksNegativeZeroAndOverflow() throws {
        XCTAssertEqual(try LiveMonitorConfiguration.validatedUID(" 0011073 \n"), 11073)
        for value in ["", "0", "-1", "+1", "1.5", "１１０７３", "https://space.bilibili.com/11073", "9223372036854775808"] {
            XCTAssertThrowsError(try LiveMonitorConfiguration.validatedUID(value), value)
        }
    }

    func testDefaultConfigurationMatchesAndroidButDoesNotEnableMonitoring() {
        let configuration = LiveMonitorConfiguration()
        XCTAssertEqual(configuration.uid, 11073)
        XCTAssertFalse(configuration.isEnabled)
    }

    func testAppAndWidgetStoresShareConfigurationAndRejectOutOfOrderResults() throws {
        let directory = try makeDirectory()
        let appStore = LiveMonitorStore(directoryURL: directory)
        let widgetStore = LiveMonitorStore(directoryURL: directory)
        let configuration = try appStore.configure(uid: 11073, isEnabled: true).configuration
        XCTAssertEqual(try widgetStore.load().configuration, configuration)
        let date = Date()
        let latest = snapshot(status: .live, at: date)
        _ = try appStore.record(snapshot: latest, errorMessage: nil, attemptedAt: date, configuration: configuration)
        _ = try widgetStore.record(snapshot: snapshot(status: .offline, at: date.addingTimeInterval(-20)),
                                   errorMessage: nil, attemptedAt: date.addingTimeInterval(-20), configuration: configuration)
        XCTAssertEqual(try appStore.load().snapshot, latest)
    }

    func testUIDChangeClearsCacheAndRejectsOldRequests() throws {
        let store = LiveMonitorStore(directoryURL: try makeDirectory())
        let previous = try store.configure(uid: 11073, isEnabled: true).configuration
        _ = try store.record(snapshot: snapshot(), errorMessage: nil, attemptedAt: Date(), configuration: previous)
        let updated = try store.configure(uid: 42, isEnabled: true)
        XCTAssertNil(updated.snapshot)
        XCTAssertNil(updated.lastAttemptAt)
        let result = try store.record(snapshot: snapshot(), errorMessage: "old request", attemptedAt: Date(), configuration: previous)
        XCTAssertEqual(result.configuration.uid, 42)
        XCTAssertNil(result.snapshot)
        XCTAssertNil(result.errorMessage)
    }

    func testCorruptStateIsBackedUpAndCanBeReconfigured() throws {
        let directory = try makeDirectory()
        let stateDirectory = directory.appendingPathComponent("LiveMonitor", isDirectory: true)
        try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
        let corruptData = Data("{incomplete JSON".utf8)
        try corruptData.write(to: stateDirectory.appendingPathComponent("state.json"))
        let store = LiveMonitorStore(directoryURL: directory)
        let recovered = try store.load()
        XCTAssertFalse(recovered.configuration.isEnabled)
        XCTAssertNotNil(recovered.errorMessage)
        let backup = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: stateDirectory, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("state.corrupt-") })
        XCTAssertEqual(try Data(contentsOf: backup), corruptData)
        _ = try store.configure(uid: 42, isEnabled: true)
        let configured = try store.load()
        XCTAssertEqual(configured.configuration.uid, 42)
        XCTAssertTrue(configured.configuration.isEnabled)
        XCTAssertNil(configured.errorMessage)
    }

    func testFailureRetainsPreviousStatusWithoutPresentingItAsFresh() async throws {
        let store = LiveMonitorStore(directoryURL: try makeDirectory())
        let configuration = try store.configure(uid: 11073, isEnabled: true).configuration
        let previous = snapshot(status: .replay)
        _ = try store.record(snapshot: previous, errorMessage: nil,
                             attemptedAt: Date().addingTimeInterval(-120), configuration: configuration)
        let service = LiveMonitorService(store: store, client: FailingLiveClient())
        let result = await service.refresh(force: true)
        XCTAssertEqual(result.snapshot, previous)
        XCTAssertNotNil(result.errorMessage)
        XCTAssertEqual(result.headline(at: Date()), "上次轮播中")
    }

    func testDisabledMonitoringDoesNotMakeNetworkRequest() async throws {
        let client = CountingLiveClient()
        let service = LiveMonitorService(store: LiveMonitorStore(directoryURL: try makeDirectory()), client: client)
        let result = await service.refresh(force: true)
        XCTAssertFalse(result.configuration.isEnabled)
        let calls = await client.calls
        XCTAssertEqual(calls, 0)
    }

    func testRecentAttemptUsesSharedCacheForWidgetRefresh() async throws {
        let store = LiveMonitorStore(directoryURL: try makeDirectory())
        let configuration = try store.configure(uid: 11073, isEnabled: true).configuration
        let expected = snapshot()
        _ = try store.record(snapshot: expected, errorMessage: nil, attemptedAt: Date(), configuration: configuration)
        let client = CountingLiveClient()
        let service = LiveMonitorService(store: store, client: client)
        let result = await service.refresh(force: false)
        XCTAssertEqual(result.snapshot, expected)
        let calls = await client.calls
        XCTAssertEqual(calls, 0)
    }

    func testDisablingDuringRefreshCannotRestoreLiveStatus() async throws {
        let store = LiveMonitorStore(directoryURL: try makeDirectory())
        let client = SuspendedLiveClient()
        let service = LiveMonitorService(store: store, client: client)
        _ = try await service.updateConfiguration(uid: "11073", isEnabled: true)
        let refresh = Task { await service.refresh(force: true) }
        await client.waitUntilStarted()
        _ = try await service.updateConfiguration(uid: "11073", isEnabled: false)
        await client.finish(with: snapshot())
        let result = await refresh.value
        XCTAssertFalse(result.configuration.isEnabled)
        XCTAssertNil(result.snapshot)
        XCTAssertEqual(result.widgetURL, LiveMonitorConstants.configurationURL)
    }

    func testChangingUIDDuringRefreshCannotDisplayPreviousRoom() async throws {
        let client = SuspendedLiveClient()
        let service = LiveMonitorService(store: LiveMonitorStore(directoryURL: try makeDirectory()), client: client)
        _ = try await service.updateConfiguration(uid: "11073", isEnabled: true)
        let refresh = Task { await service.refresh(force: true) }
        await client.waitUntilStarted()
        _ = try await service.updateConfiguration(uid: "42", isEnabled: true)
        await client.finish(with: snapshot())
        let result = await refresh.value
        XCTAssertEqual(result.configuration.uid, 42)
        XCTAssertNil(result.snapshot)
    }

    func testStaleSnapshotIsExplicitlyHistoricalAndKeepsRoomLink() {
        let date = Date(timeIntervalSince1970: 1_000)
        let state = LiveMonitorState(configuration: LiveMonitorConfiguration(isEnabled: true),
                                     snapshot: snapshot(at: date))
        XCTAssertEqual(state.headline(at: date), "直播中")
        XCTAssertEqual(state.headline(at: date.addingTimeInterval(3600)), "上次直播中")
        XCTAssertEqual(state.widgetURL.absoluteString, "mgaide://live-monitor?room_id=21320551")
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("live-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        directories.append(directory)
        return directory
    }

    private func snapshot(status: LiveRoomStatus = .live, at date: Date = Date()) -> LiveRoomSnapshot {
        LiveRoomSnapshot(uid: 11073, roomID: 21320551, status: status, title: "测试直播间", fetchedAt: date)
    }
}

final class BiliLiveClientTests: XCTestCase {
    private var hosts: [String] = []
    private var sessions: [URLSession] = []

    override func tearDown() {
        for host in hosts { LiveMockURLProtocol.unregister(host: host) }
        for session in sessions { session.invalidateAndCancel() }
        hosts = []
        sessions = []
    }

    func testParsesUIDRoomAndStringStatusWithTitle() async throws {
        let client = makeClient { request in
            XCTAssertFalse(request.httpShouldHandleCookies)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://live.bilibili.com/")
            switch request.url!.path {
            case "/live_user/v1/Master/info":
                XCTAssertEqual(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.query, "uid=11073")
                return .init(body: #"{"code":0,"data":{"room_id":"21320551"}}"#)
            case "/room/v1/Room/room_init":
                return .init(body: #"{"code":0,"data":{"live_status":"2"}}"#)
            case "/room/v1/Room/get_info":
                return .init(body: #"{"code":0,"data":{"title":"  轮播测试  "}}"#)
            default: throw URLError(.badURL)
            }
        }
        let result = try await client.fetchStatus(uid: 11073)
        XCTAssertEqual(result.uid, 11073)
        XCTAssertEqual(result.roomID, 21320551)
        XCTAssertEqual(result.status, .replay)
        XCTAssertEqual(result.title, "轮播测试")
    }

    func testAPIFailureIsNotInterpretedAsOffline() async throws {
        let client = makeClient { _ in .init(body: #"{"code":-412,"message":"blocked","data":[]}"#) }
        do {
            _ = try await client.fetchStatus(uid: 11073)
            XCTFail("Expected API error")
        } catch {
            XCTAssertEqual(error as? LiveMonitorError, .apiCode(-412))
        }
    }

    func testMissingRoomIsReported() async throws {
        let client = makeClient { _ in .init(body: #"{"code":0,"data":{"room_id":0}}"#) }
        do {
            _ = try await client.fetchStatus(uid: 42)
            XCTFail("Expected no-room error")
        } catch {
            XCTAssertEqual(error as? LiveMonitorError, .noRoom)
        }
    }

    func testMissingStatusIsNotInterpretedAsOffline() async throws {
        let client = makeClient { request in
            .init(body: request.url!.path.contains("Master")
                  ? #"{"code":0,"data":{"room_id":123}}"# : #"{"code":0,"data":{}}"#)
        }
        do {
            _ = try await client.fetchStatus(uid: 11073)
            XCTFail("Expected malformed-response error")
        } catch {
            XCTAssertEqual(error as? LiveMonitorError, .invalidResponse)
        }
    }

    func testOptionalTitleFailureDoesNotDiscardLiveStatus() async throws {
        let client = makeClient { request in
            switch request.url!.path {
            case "/live_user/v1/Master/info": return .init(body: #"{"code":0,"data":{"room_id":123}}"#)
            case "/room/v1/Room/room_init": return .init(body: #"{"code":0,"data":{"live_status":1}}"#)
            default: return .init(status: 503, body: "unavailable")
            }
        }
        let result = try await client.fetchStatus(uid: 11073)
        XCTAssertEqual(result.status, .live)
        XCTAssertNil(result.title)
    }

    private func makeClient(handler: @escaping (URLRequest) throws -> LiveMockURLProtocol.Response) -> BiliLiveClient {
        let host = "live-\(UUID().uuidString.lowercased()).invalid"
        hosts.append(host)
        LiveMockURLProtocol.register(host: host, handler: handler)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LiveMockURLProtocol.self]
        let session = URLSession(configuration: configuration)
        sessions.append(session)
        return BiliLiveClient(session: session, baseURL: URL(string: "https://\(host)")!)
    }
}

private struct FailingLiveClient: BiliLiveClientProtocol {
    func fetchStatus(uid: Int64) async throws -> LiveRoomSnapshot { throw URLError(.notConnectedToInternet) }
}

private actor CountingLiveClient: BiliLiveClientProtocol {
    private(set) var calls = 0
    func fetchStatus(uid: Int64) async throws -> LiveRoomSnapshot {
        calls += 1
        return LiveRoomSnapshot(uid: uid, roomID: 123, status: .offline, title: nil, fetchedAt: Date())
    }
}

private actor SuspendedLiveClient: BiliLiveClientProtocol {
    private var resultContinuation: CheckedContinuation<LiveRoomSnapshot, Never>?
    private var startedContinuation: CheckedContinuation<Void, Never>?
    private var hasStarted = false

    func fetchStatus(uid: Int64) async throws -> LiveRoomSnapshot {
        hasStarted = true
        startedContinuation?.resume()
        startedContinuation = nil
        return await withCheckedContinuation { resultContinuation = $0 }
    }

    func waitUntilStarted() async {
        if hasStarted { return }
        await withCheckedContinuation { startedContinuation = $0 }
    }

    func finish(with snapshot: LiveRoomSnapshot) {
        resultContinuation?.resume(returning: snapshot)
        resultContinuation = nil
    }
}

private final class LiveMockURLProtocol: URLProtocol {
    struct Response {
        var status = 200
        var body: String
    }

    private static let lock = NSLock()
    private static var handlers: [String: (URLRequest) throws -> Response] = [:]

    static func register(host: String, handler: @escaping (URLRequest) throws -> Response) {
        lock.lock()
        defer { lock.unlock() }
        handlers[host] = handler
    }

    static func unregister(host: String) {
        lock.lock()
        defer { lock.unlock() }
        handlers[host] = nil
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let handler = Self.handlers[request.url?.host ?? ""]
        Self.lock.unlock()
        do {
            guard let handler else { throw URLError(.unsupportedURL) }
            let result = try handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: result.status,
                                           httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(result.body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
