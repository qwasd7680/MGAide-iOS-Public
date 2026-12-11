import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import MGAide

final class FeedbackViewModelTests: XCTestCase {
    @MainActor
    func testFailedSubmissionSurvivesRelaunchAndRetriesIdenticalPayload() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FeedbackDraftStore(directory: directory)
        let identity = FeedbackIdentity(uid: "123", username: "测试")
        let service = FeedbackViewModelServiceMock()
        service.failSubmissions = 1
        let model = FeedbackViewModel(store: store)
        await model.selectIdentity(identity)
        model.draft.title = "播放中断"
        model.draft.description = "切换到蓝牙耳机后停止播放"
        model.draft.attachments = [FeedbackAttachment(data: Data([1, 2, 3]), fileName: "screenshot.jpg")]
        model.draft.diagnostics = "A fixed, reviewed snapshot"
        let submitted = await model.submit(using: service)
        XCTAssertFalse(submitted)
        XCTAssertTrue(model.draft.isAwaitingRetry)
        XCTAssertNotNil(model.submissionError)
        XCTAssertEqual(model.draft.attachments.count, 1)

        let relaunched = FeedbackViewModel(store: store)
        await relaunched.selectIdentity(FeedbackIdentity(uid: identity.uid, username: "新的昵称"))
        XCTAssertTrue(relaunched.draft.isAwaitingRetry)
        XCTAssertEqual(relaunched.draft.id, model.draft.id)
        let retried = await relaunched.submit(using: service)
        XCTAssertTrue(retried)
        XCTAssertEqual(service.submissions.count, 2)
        XCTAssertEqual(service.submissions[0], service.submissions[1])
        XCTAssertFalse(relaunched.draft.hasContent)
        XCTAssertEqual(relaunched.tickets.count, 1)
        let cleared = try await store.load(uid: identity.uid)
        XCTAssertNil(cleared)
    }

    @MainActor
    func testInvalidDraftNeverReachesService() async {
        let model = FeedbackViewModel(store: FeedbackMemoryDraftStore())
        let service = FeedbackViewModelServiceMock()
        await model.selectIdentity(FeedbackIdentity(uid: "123"))
        model.draft.title = " \n "
        model.draft.description = "复现步骤"
        let blank = await model.submit(using: service)
        XCTAssertFalse(blank)
        model.draft.title = String(repeating: "字", count: FeedbackViewModel.titleLimit + 1)
        let long = await model.submit(using: service)
        XCTAssertFalse(long)
        model.draft.title = "正常标题"
        model.draft.attachments = (0..<6).map { FeedbackAttachment(data: Data([1]), fileName: "\($0).jpg") }
        let manyImages = await model.submit(using: service)
        XCTAssertFalse(manyImages)
        XCTAssertTrue(service.submissions.isEmpty)
        model.draft.attachments = []
        XCTAssertNil(model.validationError)
    }

    @MainActor
    func testLateFetchCannotShowPreviousAccountResults() async {
        let model = FeedbackViewModel(store: FeedbackMemoryDraftStore())
        let service = FeedbackViewModelServiceMock()
        let first = FeedbackIdentity(uid: "123")
        let second = FeedbackIdentity(uid: "456")
        await model.selectIdentity(first)
        model.draft.title = "A 的草稿"
        let started = expectation(description: "A list begins")
        var request: CheckedContinuation<[FeedbackTicket], Error>?
        service.fetchLoader = { _ in
            try await withCheckedThrowingContinuation { request = $0; started.fulfill() }
        }
        let loading = Task { await model.reload(using: service) }
        await fulfillment(of: [started], timeout: 3)
        await model.selectIdentity(second)
        request?.resume(returning: [service.ticket(uid: first.uid)])
        await loading.value
        XCTAssertEqual(model.identity?.uid, second.uid)
        XCTAssertTrue(model.tickets.isEmpty)
        XCTAssertFalse(model.isLoading)
        model.draft.title = "B 的草稿"
        await model.selectIdentity(first)
        XCTAssertEqual(model.draft.title, "A 的草稿")
    }

    @MainActor
    func testSwitchDuringDraftLoadDoesNotEraseStoredDraft() async throws {
        let store = FeedbackMemoryDraftStore()
        var saved = FeedbackDraft()
        saved.title = "不能丢失的草稿"
        try await store.save(saved, uid: "123")
        let started = expectation(description: "Draft A is loading")
        await store.suspendLoad(uid: "123", started: started)
        let model = FeedbackViewModel(store: store)
        let firstLoad = Task { await model.selectIdentity(FeedbackIdentity(uid: "123")) }
        await fulfillment(of: [started], timeout: 3)
        await model.selectIdentity(FeedbackIdentity(uid: "456"))
        await store.resumeLoad()
        await firstLoad.value
        XCTAssertEqual(model.identity?.uid, "456")
        let retained = try await store.load(uid: "123")
        XCTAssertEqual(retained?.title, saved.title)
    }

    @MainActor
    func testStaleListCannotEraseJustSubmittedTicket() async {
        let model = FeedbackViewModel(store: FeedbackMemoryDraftStore())
        let service = FeedbackViewModelServiceMock()
        await model.selectIdentity(FeedbackIdentity(uid: "123"))
        let started = expectation(description: "Old list begins")
        var request: CheckedContinuation<[FeedbackTicket], Error>?
        service.fetchLoader = { _ in
            try await withCheckedThrowingContinuation { request = $0; started.fulfill() }
        }
        let loading = Task { await model.reload(using: service) }
        await fulfillment(of: [started], timeout: 3)
        model.draft.title = "新反馈"
        model.draft.description = "新描述"
        let success = await model.submit(using: service)
        XCTAssertTrue(success)
        request?.resume(returning: [])
        await loading.value
        XCTAssertEqual(model.tickets.map(\.title), ["新反馈"])
    }

    @MainActor
    func testDraftDiskFailurePreventsUploadAndDoesNotClaimDurability() async {
        let store = FeedbackMemoryDraftStore()
        await store.setSaveFailure(true)
        let service = FeedbackViewModelServiceMock()
        let model = FeedbackViewModel(store: store)
        await model.selectIdentity(FeedbackIdentity(uid: "123"))
        model.draft.title = "标题"
        model.draft.description = "描述"
        let submitted = await model.submit(using: service)
        XCTAssertFalse(submitted)
        XCTAssertTrue(service.submissions.isEmpty)
        XCTAssertEqual(model.draft.title, "标题")
        XCTAssertTrue(model.submissionError?.contains("尚未上传") == true)
        XCTAssertFalse(model.submissionError?.contains("已保留") == true)
    }

    @MainActor
    func testEmptyEditedCopyRemovesEarlierSavedDraft() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FeedbackDraftStore(directory: directory)
        let model = FeedbackViewModel(store: store)
        await model.selectIdentity(FeedbackIdentity(uid: "123"))
        model.draft.title = "草稿"
        await model.persistNow()
        let oldID = model.draft.id
        model.editAsNewFeedback()
        XCTAssertNotEqual(model.draft.id, oldID)
        model.draft.title = ""
        await model.persistNow()
        let restored = try await store.load(uid: "123")
        XCTAssertNil(restored)
    }

    @MainActor
    func testReplyRetryRetainsContentAndReplyID() async {
        let service = FeedbackViewModelServiceMock()
        service.failReplies = 1
        let model = FeedbackDetailViewModel()
        model.replyText = "补充复现步骤"
        await model.send(ticket: service.ticket(), using: service)
        XCTAssertEqual(model.replyText, "补充复现步骤")
        XCTAssertNotNil(model.error)
        await model.send(ticket: service.ticket(), using: service)
        XCTAssertEqual(service.sentReplies.count, 2)
        XCTAssertEqual(service.sentReplies[0], service.sentReplies[1])
        XCTAssertTrue(model.replyText.isEmpty)
        XCTAssertNil(model.error)
    }

    @MainActor
    func testDetailRefreshUpdatesTicketStatus() async {
        let service = FeedbackViewModelServiceMock()
        let ticket = service.ticket()
        var updated = ticket
        updated.status = "已解决"
        service.fetchLoader = { _ in [updated] }
        let model = FeedbackDetailViewModel()
        await model.load(ticket: ticket, using: service)
        XCTAssertEqual(model.refreshedTicket?.status, "已解决")
        XCTAssertFalse(model.isLoading)
        XCTAssertNil(model.error)
    }

    func testGuestIdentityIsStableAndDoesNotUseGlobalIndex() {
        let suite = "FeedbackGuestTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = FeedbackGuestIdentity.resolve(defaults: defaults)
        let second = FeedbackGuestIdentity.resolve(defaults: defaults)
        XCTAssertEqual(first, second)
        XCTAssertTrue(first.uid.hasPrefix("guest_"))
        XCTAssertNotEqual(first.uid, "0")
        XCTAssertNotNil(UUID(uuidString: String(first.uid.dropFirst(6))))
    }

    @MainActor
    func testImageProcessingDownsamplesAndStripsLocationMetadata() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 3_000, height: 2_000), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 3_000, height: 2_000))
        }
        let original = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(original, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(image.cgImage), [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 24.48, kCGImagePropertyGPSLongitude: 118.08]
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let attachment = try FeedbackImageProcessor.makeAttachment(from: original as Data)
        XCTAssertLessThanOrEqual(attachment.data.count, FeedbackViewModel.attachmentByteLimit)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(attachment.data as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertNil(properties[kCGImagePropertyGPSDictionary])
        XCTAssertLessThanOrEqual(try XCTUnwrap(properties[kCGImagePropertyPixelWidth] as? Int), 1_600)
        XCTAssertLessThanOrEqual(try XCTUnwrap(properties[kCGImagePropertyPixelHeight] as? Int), 1_600)
    }
}

private actor FeedbackMemoryDraftStore: FeedbackDraftStoreProtocol {
    private var drafts: [String: FeedbackDraft] = [:]
    private var failsSave = false
    private var suspendedUID: String?
    private var started: XCTestExpectation?
    private var pendingLoad: CheckedContinuation<FeedbackDraft?, Error>?

    func setSaveFailure(_ value: Bool) { failsSave = value }
    func suspendLoad(uid: String, started: XCTestExpectation) { suspendedUID = uid; self.started = started }
    func resumeLoad() {
        let uid = suspendedUID ?? ""
        suspendedUID = nil
        pendingLoad?.resume(returning: drafts[uid])
        pendingLoad = nil
    }
    func load(uid: String) async throws -> FeedbackDraft? {
        if uid == suspendedUID {
            return try await withCheckedThrowingContinuation { continuation in
                pendingLoad = continuation
                started?.fulfill()
            }
        }
        return drafts[uid]
    }
    func save(_ draft: FeedbackDraft, uid: String) throws {
        if failsSave { throw CocoaError(.fileWriteOutOfSpace) }
        drafts[uid] = draft.hasContent ? draft : nil
    }
    func remove(uid: String, matching id: UUID) {
        if drafts[uid]?.id == id { drafts[uid] = nil }
    }
}

private final class FeedbackViewModelServiceMock: FeedbackServiceProtocol {
    var isConfigured = true
    var submissions: [FeedbackSubmission] = []
    var sentReplies: [FeedbackReply] = []
    var failSubmissions = 0
    var failReplies = 0
    var fetchLoader: ((String) async throws -> [FeedbackTicket])?

    func fetchFeedback(uid: String) async throws -> [FeedbackTicket] { try await fetchLoader?(uid) ?? [] }
    func submit(_ submission: FeedbackSubmission) async throws -> FeedbackTicket {
        submissions.append(submission)
        if failSubmissions > 0 { failSubmissions -= 1; throw URLError(.notConnectedToInternet) }
        return FeedbackTicket(folderName: submission.folderName, title: submission.title,
            description: submission.description, category: submission.category, createdAt: submission.createdAt, identity: submission.identity)
    }
    func fetchReplies(for ticket: FeedbackTicket) async throws -> [FeedbackReply] { [] }
    func sendReply(_ reply: FeedbackReply, to ticket: FeedbackTicket) async throws -> [FeedbackReply] {
        sentReplies.append(reply)
        if failReplies > 0 { failReplies -= 1; throw URLError(.notConnectedToInternet) }
        return [reply]
    }
    func fetchAttachment(_ remoteURL: String, for ticket: FeedbackTicket) async throws -> Data { Data() }
    func ticket(uid: String = "123") -> FeedbackTicket {
        FeedbackTicket(folderName: "ticket_\(uid)", title: "测试反馈", description: "描述", category: "功能异常", createdAt: .now,
            identity: FeedbackIdentity(uid: uid))
    }
}
