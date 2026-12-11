import XCTest
@testable import MGAide

final class RadarChatReliabilityTests: XCTestCase {
    func testOrdinaryBracketedMessagesAreNotAttachments() throws {
        for text in ["[你好]", "[todo:稍后回复]", "[img:a:b]", "[voice:YQ==:今天]", "[emo:两个 单词]"] {
            XCTAssertNil(RadarMedia.parts(text), text)
            XCTAssertEqual(try RadarMedia.materialize(text, allowLocalReference: false), text)
        }
        XCTAssertEqual(RadarMedia.parts("[emo:12345]")?.first, "emo")
    }

    func testBracketedTextCannotBypassTheTextLimit() {
        let atLimit = "[" + String(repeating: "a", count: 198) + "]"
        let overLimit = "[" + String(repeating: "a", count: 199) + "]"
        XCTAssertNotNil(RadarChatWire.parse(Data("MGAIDE_CHAT|peer||\(atLimit)".utf8)))
        XCTAssertNil(RadarChatWire.parse(Data("MGAIDE_CHAT|peer||\(overLimit)".utf8)))
        XCTAssertNotNil(RadarChatWire.parse(Data("MGAIDE_CHAT|peer||\(String(repeating: "🙂", count: 100))".utf8)))
        XCTAssertNil(RadarChatWire.parse(Data("MGAIDE_CHAT|peer||\(String(repeating: "🙂", count: 101))".utf8)))
    }

    func testWireRejectsEmbeddedNewlinesAndOversizedFrames() {
        XCTAssertNil(RadarChatWire.parse(Data("MGAIDE_CHAT|peer|name|one\ntwo".utf8)))
        XCTAssertNil(RadarChatWire.parse(Data(repeating: 65, count: RadarChatWire.maxLine + 1)))
        XCTAssertEqual(RadarChatWire.parse(Data("MGAIDE_CHAT|peer||hello\r\n".utf8))?.2, "hello")
        XCTAssertEqual(RadarChatWire.body("left|right\r\nnext"), "left|right  next")
        XCTAssertEqual(RadarChatWire.parse(Data("MGAIDE_CHAT|peer||\(RadarChatWire.body("left|right"))".utf8))?.2, "left|right")
    }

    func testRemoteCannotReferenceAnExistingLocalAttachment() throws {
        let url = try RadarMedia.store(Data("private attachment".utf8), name: "private.txt")
        defer { try? FileManager.default.removeItem(at: url) }
        let filename = Data("private.txt".utf8).base64EncodedString()
        let payload = "[file:\(url.lastPathComponent):\(filename)]"
        XCTAssertEqual(try RadarMedia.materialize(payload), payload)
        XCTAssertThrowsError(try RadarMedia.materialize(payload, allowLocalReference: false))
        XCTAssertEqual(try Data(contentsOf: url), Data("private attachment".utf8))
    }

    func testEmptyFilesStillWorkButEmptyPhotosAndVoiceDoNot() throws {
        let filename = Data("empty.bin".utf8).base64EncodedString()
        let payload = try RadarMedia.materialize("[file::\(filename)]", allowLocalReference: false)
        let url = try XCTUnwrap(RadarMedia.attachmentURL(in: payload))
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(try Data(contentsOf: url).count, 0)
        XCTAssertThrowsError(try RadarMedia.materialize("[img:]", allowLocalReference: false))
        XCTAssertThrowsError(try RadarMedia.materialize("[voice::1]", allowLocalReference: false))
    }

    func testHTTPUploadHeaderKeepsAndroidUnicodeNamesAndExactBounds() throws {
        let header = try XCTUnwrap(RadarChatUploadHeader.parse(uploadHeader(length: "\(RadarChatWire.maxFile)")))
        XCTAssertEqual(header.uid, "android-peer")
        XCTAssertEqual(header.name, "安卓🙂")
        XCTAssertEqual(header.filename, "中文附件.bin")
        XCTAssertEqual(header.size, RadarChatWire.maxFile)
        XCTAssertEqual(RadarChatUploadHeader.parse(uploadHeader(length: "0"))?.size, 0)
        XCTAssertNil(RadarChatUploadHeader.parse(uploadHeader(length: "\(RadarChatWire.maxFile + 1)")))
        XCTAssertNil(RadarChatUploadHeader.parse(uploadHeader(length: "-1")))
        XCTAssertNil(RadarChatUploadHeader.parse(uploadHeader(length: "+1")))
        XCTAssertNil(RadarChatUploadHeader.parse(uploadHeader(length: "99999999999999999999999999")))
    }

    func testHTTPUploadRejectsDuplicateLengthsAndOversizedHeaders() {
        var duplicate = uploadHeader(length: "10")
        duplicate.append(Data("\r\nContent-Length: 20".utf8))
        XCTAssertNil(RadarChatUploadHeader.parse(duplicate))
        var oversized = uploadHeader(length: "0")
        oversized.append(Data("\r\nX-Extra: ".utf8))
        oversized.append(Data(repeating: 65, count: RadarChatWire.maxHeader))
        XCTAssertNil(RadarChatUploadHeader.parse(oversized))
    }

    func testFileReaderRejectsOversizedFilesBeforeReadingThem() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("too-big.bin")
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: Data()))
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(RadarChatWire.maxFile + 1))
        try handle.close()
        XCTAssertThrowsError(try RadarMedia.readFile(url))
        XCTAssertThrowsError(try RadarMedia.readFile(folder))
    }

    @MainActor
    func testSendWithoutStartingFailsWithoutAddingHistory() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = RadarChat(historyURL: folder.appendingPathComponent("history.json"))
        var result: Bool?
        chat.send(peerHost: "127.0.0.1", text: "hello", peerUid: "peer") { result = $0 }
        XCTAssertEqual(result, false)
        XCTAssertTrue(chat.getAllMessages().isEmpty)
    }

    @MainActor
    func testStopCompletesPendingSendImmediatelyAndOnlyOnce() async throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = RadarChat(historyURL: folder.appendingPathComponent("history.json"))
        var results: [Bool] = []
        var states: [RadarChannelState] = []
        chat.onStateChanged = { states.append($0) }
        chat.start(uid: "local-peer", name: "测试")
        chat.send(peerHost: "127.0.0.1", text: "hello", peerUid: "other-peer") { results.append($0) }
        chat.stop()
        XCTAssertEqual(results, [false])
        XCTAssertEqual(states.last, .unavailable("雷达未开启"))
        let stateCount = states.count
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(results, [false])
        XCTAssertEqual(states.count, stateCount, "An old listener must not publish ready after stop")
        XCTAssertTrue(chat.getAllMessages().isEmpty)
    }

    @MainActor
    func testLegacyHistoryGetsPersistentUniqueMessageIDs() async throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("history.json")
        let legacy = "{\"peer\":[{\"fromUid\":\"peer\",\"fromName\":\"朋友\",\"text\":\"same text\",\"at\":100,\"mine\":false},{\"fromUid\":\"peer\",\"fromName\":\"朋友\",\"text\":\"same text\",\"at\":100,\"mine\":false}]}"
        try Data(legacy.utf8).write(to: url)
        let chat = RadarChat(historyURL: url)
        let ids = chat.getMessages(for: "peer").map(\.id)
        XCTAssertEqual(Set(ids).count, 2)
        var savedIDs: [UUID] = []
        for _ in 0..<40 {
            let data = try Data(contentsOf: url)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: [[String: Any]]])
            if let records = json["peer"], records.allSatisfy({ $0["id"] != nil }) {
                savedIDs = try JSONDecoder().decode([String: [ChatMessage]].self, from: data)["peer", default: []].map(\.id)
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(savedIDs, ids)
    }

    private func uploadHeader(length: String) -> Data {
        let sender = Data("安卓🙂".utf8).base64EncodedString()
        let filename = Data("中文附件.bin".utf8).base64EncodedString()
        return Data("POST /file HTTP/1.1\r\nX-Mgaide-Uid: android-peer\r\nX-Mgaide-Name: \(sender)\r\nX-Mgaide-File-Name: \(filename)\r\nContent-Length: \(length)".utf8)
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("RadarChatTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
