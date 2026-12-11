import XCTest
@testable import MGAide

private final class FeedbackMockURLProtocol: URLProtocol {
    struct Response {
        var status = 200
        var body = Data()
        var headers: [String: String] = [:]
    }
    private static let lock = NSLock()
    private static var handlers: [String: (URLRequest) throws -> Response] = [:]

    static func register(host: String, handler: @escaping (URLRequest) throws -> Response) {
        lock.lock()
        handlers[host] = handler
        lock.unlock()
    }

    static func unregister(host: String) {
        lock.lock()
        handlers[host] = nil
        lock.unlock()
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
            let response = HTTPURLResponse(url: request.url!, statusCode: result.status, httpVersion: "HTTP/1.1", headerFields: result.headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: result.body)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

private final class FeedbackTestServer {
    let host = "feedback-\(UUID().uuidString.lowercased()).invalid"
    let lock = NSLock()
    var files: [String: Data] = [:]
    var requests: [URLRequest] = []
    var failPath: String?
    var statusOverride: Int?
    var omitETag = false
    var conflict: ((FeedbackTestServer, String) throws -> Void)?
    private var revision = 1

    var baseURL: URL { URL(string: "https://\(host)/dav")! }
    var listPath: String { "/dav/feedback/buglist_42.json" }

    func makeService() -> FeedbackService {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FeedbackMockURLProtocol.self]
        FeedbackMockURLProtocol.register(host: host) { [weak self] request in
            guard let self else { throw URLError(.cancelled) }
            lock.lock()
            defer { lock.unlock() }
            requests.append(request)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Basic test")
            XCTAssertFalse(request.httpShouldHandleCookies)
            let path = request.url!.path
            if let statusOverride { return .init(status: statusOverride) }
            if path == failPath { return .init(status: 503) }
            switch request.httpMethod {
            case "GET":
                guard let data = files[path] else { return .init(status: 404) }
                return .init(body: data, headers: omitETag ? [:] : ["ETag": "\"\(revision)\""])
            case "MKCOL": return .init(status: 201)
            case "PUT":
                if let conflict, path.hasSuffix(".json") {
                    self.conflict = nil
                    try conflict(self, path)
                    revision += 1
                    return .init(status: 412)
                }
                if let expected = request.value(forHTTPHeaderField: "If-Match"), expected != "\"\(revision)\"" {
                    return .init(status: 412)
                }
                if request.value(forHTTPHeaderField: "If-None-Match") == "*", files[path] != nil { return .init(status: 412) }
                files[path] = Self.body(request)
                revision += 1
                return .init(status: 201)
            default: return .init(status: 405)
            }
        }
        return FeedbackService(configuration: .init(baseURL: baseURL, authorization: "Basic test"),
                               session: URLSession(configuration: configuration))
    }

    deinit { FeedbackMockURLProtocol.unregister(host: host) }

    func setJSON(_ value: Any, path: String? = nil) throws {
        files[path ?? listPath] = try JSONSerialization.data(withJSONObject: value)
    }

    func json(_ path: String? = nil) throws -> Any {
        try JSONSerialization.jsonObject(with: XCTUnwrap(files[path ?? listPath]))
    }

    static func body(_ request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var result = Data()
        var bytes = [UInt8](repeating: 0, count: 1024)
        while true {
            let count = stream.read(&bytes, maxLength: bytes.count)
            if count <= 0 { break }
            result.append(contentsOf: bytes.prefix(count))
        }
        return result
    }
}

final class FeedbackServiceTests: XCTestCase {
    private func submission(attachments: [FeedbackAttachment] = []) -> FeedbackSubmission {
        FeedbackSubmission(identity: .init(uid: "42", username: "测试用户"), title: "播放暂停", description: "切换耳机后暂停。",
                           category: "播放问题", contact: "", attachments: attachments, diagnostics: "network.request status=500")
    }

    private func ticket(folder: String = "feedback_20260925_120000_1234_42") -> FeedbackTicket {
        FeedbackTicket(folderName: folder, title: "测试", description: "描述", category: "其他", createdAt: Date(), identity: .init(uid: "42"))
    }

    private func existingBug(folder: String = "feedback_20260925_120000_existing_42") -> [String: Any] {
        ["id": 7, "folderName": folder, "uid": "42", "title": "已有问题", "timestamp": 10_000,
         "status": "已解决", "customDeveloperField": "preserve"]
    }

    func testSubmitPublishesAttachmentsAndRetryPreservesDeveloperChanges() async throws {
        let server = FeedbackTestServer()
        let service = server.makeService()
        let image = FeedbackAttachment(data: Data([0x01, 0x02]), fileName: "original.jpg")
        let submission = submission(attachments: [image])
        let result = try await service.submit(submission)
        XCTAssertEqual(result.folderName, submission.folderName)
        XCTAssertEqual(result.number, 1)
        XCTAssertEqual(result.status, "待解决")
        let folder = "/dav/feedback/\(submission.folderName)"
        XCTAssertEqual(server.files[folder + "/media_1.jpg"], image.data)
        XCTAssertEqual(server.files[folder + "/diagnostics.txt"], Data(submission.diagnostics!.utf8))
        let createIndex = try XCTUnwrap(server.requests.last(where: { $0.httpMethod == "PUT" && $0.url?.path == server.listPath }))
        XCTAssertEqual(createIndex.value(forHTTPHeaderField: "If-None-Match"), "*")

        var root = try XCTUnwrap(try server.json() as? [String: Any])
        var bugs = try XCTUnwrap(root["bugs"] as? [[String: Any]])
        bugs[0]["status"] = "已解决"
        root["bugs"] = bugs
        try server.setJSON(root)
        let count = server.requests.count
        let retried = try await service.submit(submission)
        XCTAssertEqual(retried.status, "已解决")
        XCTAssertEqual(server.requests.count, count + 1, "Idempotent retry should only read the index")
        let items = try await service.fetchFeedback(uid: "42")
        XCTAssertEqual(items.count, 1)
    }

    func testAttachmentFailureDoesNotPublishAndRetryReusesFolder() async throws {
        let server = FeedbackTestServer()
        let service = server.makeService()
        let submission = submission(attachments: [.init(data: Data([1]), fileName: "photo.jpg")])
        server.failPath = "/dav/feedback/\(submission.folderName)/media_1.jpg"
        do { _ = try await service.submit(submission); XCTFail("Expected upload failure") }
        catch { XCTAssertEqual(error as? FeedbackServiceError, .httpStatus(503)) }
        XCTAssertNil(server.files[server.listPath])
        server.failPath = nil
        _ = try await service.submit(submission)
        let folders = server.requests.filter { $0.httpMethod == "MKCOL" && $0.url?.path != "/dav/feedback" }
        XCTAssertEqual(Set(folders.compactMap { $0.url?.path }), ["/dav/feedback/\(submission.folderName)"])
    }

    func testIndexConflictPreservesConcurrentAndUnknownFields() async throws {
        let server = FeedbackTestServer()
        try server.setJSON(["bugs": [existingBug()], "serverMetadata": ["schema": 9]])
        server.conflict = { server, path in
            var root = try XCTUnwrap(try server.json(path) as? [String: Any])
            var bugs = try XCTUnwrap(root["bugs"] as? [[String: Any]])
            bugs.append(["id": 8, "folderName": "feedback_concurrent_42", "uid": "42", "title": "其他设备", "timestamp": 20_000])
            root["bugs"] = bugs
            try server.setJSON(root, path: path)
        }
        let result = try await server.makeService().submit(submission())
        XCTAssertEqual(result.number, 9)
        let root = try XCTUnwrap(try server.json() as? [String: Any])
        let bugs = try XCTUnwrap(root["bugs"] as? [[String: Any]])
        XCTAssertEqual(bugs.count, 3)
        XCTAssertEqual(bugs[1]["customDeveloperField"] as? String, "preserve")
        XCTAssertEqual((root["serverMetadata"] as? [String: Int])?["schema"], 9)
        XCTAssertEqual(server.requests.filter { $0.httpMethod == "PUT" && $0.url?.path == server.listPath }.count, 2)
    }

    func testRepliesPreserveConcurrentDeveloperMetadataAndDeduplicateRetry() async throws {
        let server = FeedbackTestServer()
        let ticket = ticket()
        let path = "/dav/feedback/\(ticket.folderName)/replies.json"
        try server.setJSON([["role": "developer", "content": "请补充步骤", "timestamp": 1000, "internalTag": "preserve"]], path: path)
        server.conflict = { server, path in
            var array = try XCTUnwrap(try server.json(path) as? [[String: Any]])
            array.append(["role": "developer", "content": "已经定位", "timestamp": 2000])
            try server.setJSON(array, path: path)
        }
        let service = server.makeService()
        let reply = FeedbackReply(content: "复现步骤如下")
        let replies = try await service.sendReply(reply, to: ticket)
        XCTAssertEqual(replies.count, 3)
        let array = try XCTUnwrap(try server.json(path) as? [[String: Any]])
        XCTAssertEqual(array[0]["internalTag"] as? String, "preserve")
        XCTAssertEqual(array.last?["clientReplyId"] as? String, reply.id)
        let count = server.requests.count
        let retried = try await service.sendReply(reply, to: ticket)
        XCTAssertEqual(retried.count, 3)
        XCTAssertEqual(server.requests.count, count + 1)
    }

    func testFailedReadAndMalformedJSONNeverBecomeEmptyWritableList() async throws {
        let server = FeedbackTestServer()
        let service = server.makeService()
        server.statusOverride = 401
        do { _ = try await service.submit(submission()); XCTFail("Expected HTTP error") }
        catch { XCTAssertEqual(error as? FeedbackServiceError, .httpStatus(401)) }
        XCTAssertEqual(server.requests.map(\.httpMethod), ["GET"])
        server.statusOverride = nil
        server.files[server.listPath] = Data("not JSON".utf8)
        do { _ = try await service.submit(submission()); XCTFail("Expected malformed data error") }
        catch { XCTAssertEqual(error as? FeedbackServiceError, .invalidResponse) }
        XCTAssertTrue(server.requests.allSatisfy { $0.httpMethod == "GET" })
    }

    func testMissingETagPreventsReplacingExistingReplies() async throws {
        let server = FeedbackTestServer()
        let ticket = ticket()
        try server.setJSON([], path: "/dav/feedback/\(ticket.folderName)/replies.json")
        server.omitETag = true
        do { _ = try await server.makeService().sendReply(.init(content: "补充"), to: ticket); XCTFail("Expected missing ETag") }
        catch { XCTAssertEqual(error as? FeedbackServiceError, .missingETag) }
        XCTAssertEqual(server.requests.map(\.httpMethod), ["GET"])
    }

    func testMissingIndexETagRejectsSubmissionBeforeUploadingAttachments() async throws {
        let server = FeedbackTestServer()
        try server.setJSON(["bugs": [existingBug()]])
        server.omitETag = true
        do { _ = try await server.makeService().submit(submission()); XCTFail("Expected missing ETag") }
        catch { XCTAssertEqual(error as? FeedbackServiceError, .missingETag) }
        XCTAssertEqual(server.requests.map(\.httpMethod), ["GET"])
    }

    func testValidAuthenticatedAttachmentLoadsAndOutsidePathsAreRejected() async throws {
        let server = FeedbackTestServer()
        let service = server.makeService()
        let ticket = ticket()
        let path = "/dav/feedback/\(ticket.folderName)/media_1.jpg"
        server.files[path] = Data([1, 2, 3])
        let valid = "https://\(server.host)\(path)"
        let image = try await service.fetchAttachment(valid, for: ticket)
        XCTAssertEqual(image, Data([1, 2, 3]))
        for invalid in ["https://other.invalid\(path)", valid + "?secret=1",
                        "https://\(server.host)/dav/feedback/feedback_other_42/media_1.jpg",
                        "https://\(server.host)/dav/feedback/\(ticket.folderName)/../media_1.jpg"] {
            do { _ = try await service.fetchAttachment(invalid, for: ticket); XCTFail("Expected unsafe path") }
            catch { XCTAssertEqual(error as? FeedbackServiceError, .unsafePath) }
        }
        XCTAssertEqual(server.requests.count, 1)
    }

    func testUnsafeIdentityAndUnconfiguredServiceDoNotRequestNetwork() async throws {
        let server = FeedbackTestServer()
        let service = server.makeService()
        for uid in ["", "../42", "42/../99", "all", "42?query"] {
            do { _ = try await service.fetchFeedback(uid: uid); XCTFail("Expected invalid identity") }
            catch { XCTAssertEqual(error as? FeedbackServiceError, .unsafePath) }
        }
        XCTAssertTrue(server.requests.isEmpty)
        let invalid = FeedbackService(configuration: .init(baseURL: server.baseURL, authorization: "$(FEEDBACK_AUTHORIZATION)"))
        XCTAssertFalse(invalid.isConfigured)
        do { _ = try await invalid.fetchFeedback(uid: "42"); XCTFail("Expected missing configuration") }
        catch { XCTAssertEqual(error as? FeedbackServiceError, .notConfigured) }
    }

    func testGuestListReadsOnlyOwnShardAndFiltersMismatchedOwner() async throws {
        let server = FeedbackTestServer()
        let uid = "guest_12345678-ABCD"
        try server.setJSON(["bugs": [existingBug()]], path: "/dav/feedback/buglist_\(uid).json")
        let items = try await server.makeService().fetchFeedback(uid: uid)
        XCTAssertTrue(items.isEmpty)
        XCTAssertEqual(server.requests.map { $0.url!.path }, ["/dav/feedback/buglist_\(uid).json"])
    }

    func testRedirectStatusIsRejectedWithoutTreatingBodyAsFeedback() async throws {
        let server = FeedbackTestServer()
        server.statusOverride = 302
        do { _ = try await server.makeService().fetchFeedback(uid: "42"); XCTFail("Expected rejected redirect") }
        catch { XCTAssertEqual(error as? FeedbackServiceError, .httpStatus(302)) }
        XCTAssertEqual(server.requests.count, 1)
    }
}
