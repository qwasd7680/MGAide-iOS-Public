import XCTest
@testable import MGAide

final class DiagnosticLoggerTests: XCTestCase {
    private var directories: [URL] = []

    override func tearDownWithError() throws {
        for directory in directories {
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
        }
        try super.tearDownWithError()
    }

    private func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DiagnosticLoggerTests-\(UUID())")
        directories.append(url)
        return url
    }

    func testAllowlistRemovesCredentialsPathsQueriesAndErrorDetailsFromMemoryAndDisk() async throws {
        let directory = temporaryDirectory()
        let logger = DiagnosticLogger(directory: directory)
        let url = URL(string: "https://private-account:secret-password@custom-content.example/private-song?token=secret-token#private-fragment")!
        let error = NSError(domain: NSURLErrorDomain, code: -1009,
            userInfo: [NSLocalizedDescriptionKey: "private-message", NSURLErrorFailingURLErrorKey: url])
        logger.record(.networkRequest, level: .error,
            metadata: .init(url: url, statusCode: 503, duration: 0.125, error: error))
        logger.record(.networkRequest, metadata: .init(
            url: URL(string: "https://private-uid.custom-content.example/private-song"),
            error: NSError(domain: "private-custom-domain", code: 9)))
        logger.record(.lyricsFailed, metadata: .init(url: URL(fileURLWithPath: "/Users/private-name/private-song.lrc")))

        let snapshot = await logger.snapshot()
        let disk = try String(contentsOf: directory.appendingPathComponent("events.json"), encoding: .utf8)
        XCTAssertEqual(snapshot.entryCount, 3)
        XCTAssertTrue(snapshot.persistenceAvailable)
        XCTAssertEqual(snapshot.text.components(separatedBy: "host=other").count - 1, 2)
        XCTAssertTrue(snapshot.text.contains("host=local_file"))
        XCTAssertTrue(snapshot.text.contains("error_domain=NSURLErrorDomain error_code=-1009"))
        XCTAssertTrue(snapshot.text.contains("duration_ms=125"))
        for value in ["private-account", "secret-password", "private-song", "secret-token", "private-fragment",
                      "private-message", "private-uid", "private-custom-domain", "private-name", "custom-content.example"] {
            XCTAssertFalse(snapshot.text.contains(value), value)
            XCTAssertFalse(disk.contains(value), value)
        }
    }

    func testPersistsAcrossInstancesAndRetainsNewestEntries() async {
        let directory = temporaryDirectory()
        let logger = DiagnosticLogger(directory: directory, maxEntries: 2)
        logger.record(.appLaunched)
        logger.record(.audioReady)
        logger.record(.audioFailed)
        let original = await logger.snapshot()
        let restored = await DiagnosticLogger(directory: directory, maxEntries: 2).snapshot()
        XCTAssertEqual(original.text, restored.text)
        XCTAssertEqual(restored.entryCount, 2)
        XCTAssertFalse(restored.text.contains("app.launched"))
        XCTAssertTrue(restored.text.contains("audio.ready"))
        XCTAssertTrue(restored.text.contains("audio.failed"))
    }

    func testByteLimitRotatesEntriesWithoutTruncatingJSON() async throws {
        let directory = temporaryDirectory()
        let logger = DiagnosticLogger(directory: directory, maxBytes: 1_024)
        for _ in 0..<30 {
            logger.record(.networkRequest, metadata: .init(url: URL(string: "https://content.example/"),
                statusCode: 200, duration: 1.23, error: URLError(.timedOut), count: 100, byteCount: 10_000))
        }
        let snapshot = await logger.snapshot()
        let data = try Data(contentsOf: directory.appendingPathComponent("events.json"))
        XCTAssertLessThanOrEqual(data.count, 1_024)
        XCTAssertGreaterThan(snapshot.entryCount, 0)
        XCTAssertLessThan(snapshot.entryCount, 30)
        XCTAssertEqual((try JSONSerialization.jsonObject(with: data) as? [Any])?.count, snapshot.entryCount)
    }

    func testExpiresOldEntriesWhenReopenedEvenWithoutNewEvents() async {
        let directory = temporaryDirectory()
        let originalDate = Date(timeIntervalSince1970: 1_700_000_000)
        let oldLogger = DiagnosticLogger(directory: directory, now: { originalDate })
        oldLogger.record(.appLaunched)
        let original = await oldLogger.snapshot()
        XCTAssertEqual(original.entryCount, 1)
        let nextWeek = originalDate.addingTimeInterval(8 * 86_400)
        let reopened = DiagnosticLogger(directory: directory, now: { nextWeek })
        let expired = await reopened.snapshot()
        XCTAssertEqual(expired.entryCount, 0)
    }

    func testClearRemovesPersistedEvents() async throws {
        let directory = temporaryDirectory()
        let logger = DiagnosticLogger(directory: directory)
        logger.record(.audioFailed)
        _ = await logger.snapshot()
        try await logger.clear()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("events.json").path))
        let restored = await DiagnosticLogger(directory: directory).snapshot()
        XCTAssertEqual(restored.entryCount, 0)
    }

    func testDisabledRecordingIsPersistedAndDoesNotAddEvents() async {
        let suite = "DiagnosticLoggerTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = temporaryDirectory()
        let logger = DiagnosticLogger(directory: directory, defaults: defaults)
        logger.setEnabled(false)
        logger.record(.appLaunched)
        let disabled = await logger.snapshot()
        XCTAssertFalse(logger.isEnabled)
        XCTAssertEqual(disabled.entryCount, 0)
        let reopened = DiagnosticLogger(directory: directory, defaults: defaults)
        XCTAssertFalse(reopened.isEnabled)
        _ = await reopened.snapshot()
        logger.setEnabled(true)
        logger.record(.audioReady)
        let enabled = await logger.snapshot()
        XCTAssertTrue(logger.isEnabled)
        XCTAssertEqual(enabled.entryCount, 1)
    }

    func testConcurrentWritersKeepStoreValidAndBounded() async throws {
        let directory = temporaryDirectory()
        let logger = DiagnosticLogger(directory: directory, maxEntries: 25)
        DispatchQueue.concurrentPerform(iterations: 100) { _ in logger.record(.audioReady) }
        let snapshot = await logger.snapshot()
        XCTAssertEqual(snapshot.entryCount, 25)
        let data = try Data(contentsOf: directory.appendingPathComponent("events.json"))
        XCTAssertEqual((try JSONSerialization.jsonObject(with: data) as? [Any])?.count, 25)
    }

    func testInvalidNumbersAreClampedAndNonfiniteDurationIsOmitted() async {
        let logger = DiagnosticLogger(directory: temporaryDirectory())
        logger.record(.networkRequest, metadata: .init(statusCode: Int.max, duration: .infinity,
            error: NSError(domain: NSURLErrorDomain, code: Int.min), count: -99,
            byteCount: Int.max, reasonCode: Int.max))
        let snapshot = await logger.snapshot()
        XCTAssertTrue(snapshot.text.contains("status=599"))
        XCTAssertTrue(snapshot.text.contains("error_code=-1000000"))
        XCTAssertTrue(snapshot.text.contains("count=0"))
        XCTAssertTrue(snapshot.text.contains("bytes=1000000000"))
        XCTAssertTrue(snapshot.text.contains("reason=1000"))
        XCTAssertFalse(snapshot.text.contains("duration_ms"))
    }

    func testCorruptOrUnknownSchemaIsDiscarded() async throws {
        let directory = temporaryDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("[{\"event\":\"private-content\"}]".utf8).write(to: directory.appendingPathComponent("events.json"))
        let logger = DiagnosticLogger(directory: directory)
        let snapshot = await logger.snapshot()
        XCTAssertEqual(snapshot.entryCount, 0)
        XCTAssertFalse(snapshot.text.contains("private-content"))
        XCTAssertTrue(snapshot.persistenceAvailable)
    }
}
