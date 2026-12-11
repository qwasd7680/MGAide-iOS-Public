import XCTest
@testable import MGAide

final class MemorialDayTests: XCTestCase {
	private let timeZone = TimeZone(secondsFromGMT: 8 * 3600)!

	private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12, timeZone: TimeZone? = nil) -> Date {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = timeZone ?? self.timeZone
		return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
	}

	private func entry(_ dates: String, title: String = "纪念日", index: Int = 0) -> MemorialDayEntry {
		MemorialDayEntry(index: index, title: title, content: "备注", dates: dates.split(separator: ",").compactMap { MemorialDayDate.parse(String($0)) })
	}

	func testSourceDecodingAcceptsAnnualAndMultipleDatedEntries() throws {
		let json = #"[{"index":4,"title":"Hanser·生日","content":null,"date":"5.15"},{"index":3,"title":"演唱会","date":"2026.8.22, 2026.8.23"}]"#
		let entries = try MemorialDayService.decode(Data(json.utf8))
		XCTAssertEqual(entries.count, 2)
		XCTAssertEqual(entries[0].content, "")
		XCTAssertTrue(entries[0].isHanserBirthday)
		XCTAssertNil(entries[0].dates[0].year)
		XCTAssertEqual(entries[1].dates.count, 2)
		XCTAssertEqual(entries[1].dateLabel, "2026年8月22日、2026年8月23日")
	}

	func testMalformedRowsAndDatesAreSkippedWithoutDiscardingValidData() throws {
		let json = #"[null,5,{"title":"","date":"5.15"},{"title":"错误","date":"13.1,0.1,4.31,2023.2.29,1.0,1.-1,1.1.1.1"},{"title":"有效","date":"bad,2024.2.29, 5.15"},{"title":2,"date":"5.15"}]"#
		let entries = try MemorialDayService.decode(Data(json.utf8))
		XCTAssertEqual(entries.map(\.title), ["有效"])
		XCTAssertEqual(entries[0].dates.count, 2)
	}

	func testEmptyFeedIsValidButMalformedFeedShowsFailure() throws {
		XCTAssertEqual(try MemorialDayService.decode(Data("[]".utf8)), [])
		for json in ["not JSON", "{}", "null", #"[{"title":"错误","date":"13.1"}]"#] {
			XCTAssertThrowsError(try MemorialDayService.decode(Data(json.utf8))) {
				XCTAssertEqual($0 as? MemorialDayServiceError, .invalidResponse)
			}
		}
	}

	func testDuplicateRowsDoNotCreateDuplicateIdentities() throws {
		let row = #"{"index":1,"title":"纪念日","date":"2020.7.29"}"#
		let entries = try MemorialDayService.decode(Data("[\(row),\(row)]".utf8))
		XCTAssertEqual(entries.count, 1)
	}

	func testTodayIsBothPreviousAndNextOccurrence() throws {
		let result = try XCTUnwrap(MemorialDayCalculator(timeZone: timeZone).occurrence(of: entry("2020.7.29"), on: date(2026, 7, 29)))
		XCTAssertTrue(result.isToday)
		XCTAssertEqual(result.daysUntilNext, 0)
		XCTAssertEqual(result.previousDate, result.nextDate)
		XCTAssertEqual(result.countdownLabel, "今天")
		XCTAssertEqual(result.totalDays, 2191)
	}

	func testYearBoundaryCountsCalendarDaysAndRepeatsOriginalDates() throws {
		let result = try XCTUnwrap(MemorialDayCalculator(timeZone: timeZone).occurrence(of: entry("2021.1.1"), on: date(2026, 12, 31, hour: 23)))
		XCTAssertEqual(result.daysUntilNext, 1)
		XCTAssertEqual(result.nextDate, date(2027, 1, 1, hour: 0))
		XCTAssertEqual(result.previousDate, date(2026, 1, 1, hour: 0))
	}

	func testAnnualBirthdayHasNoElapsedDays() throws {
		let result = try XCTUnwrap(MemorialDayCalculator(timeZone: timeZone).occurrence(of: entry("5.15"), on: date(2026, 5, 16)))
		XCTAssertNil(result.totalDays)
		XCTAssertEqual(result.daysUntilNext, 364)
		XCTAssertEqual(result.distanceLabel, "距下次 364天")
	}

	func testLeapDayUsesFebruary28InCommonYearAndFebruary29InLeapYear() throws {
		let calculator = MemorialDayCalculator(timeZone: timeZone)
		let item = entry("2024.2.29")
		let commonYear = try XCTUnwrap(calculator.occurrence(of: item, on: date(2025, 2, 27)))
		XCTAssertEqual(commonYear.nextDate, date(2025, 2, 28, hour: 0))
		XCTAssertEqual(commonYear.daysUntilNext, 1)
		let leapYear = try XCTUnwrap(calculator.occurrence(of: item, on: date(2028, 2, 28)))
		XCTAssertEqual(leapYear.nextDate, date(2028, 2, 29, hour: 0))
		XCTAssertEqual(leapYear.daysUntilNext, 1)
		XCTAssertNotNil(MemorialDayDate.parse("2.29"))
		XCTAssertNil(MemorialDayDate.parse("2025.2.29"))
	}

	func testMultipleDatesUseNearestAnniversaryAndEarliestActualOrigin() throws {
		let item = entry("2021.12.31,2021.1.1,8.22")
		let result = try XCTUnwrap(MemorialDayCalculator(timeZone: timeZone).occurrence(of: item, on: date(2022, 8, 21)))
		XCTAssertEqual(result.nextDate, date(2022, 8, 22, hour: 0))
		XCTAssertEqual(result.daysUntilNext, 1)
		XCTAssertEqual(result.previousDate, date(2022, 1, 1, hour: 0))
		XCTAssertEqual(result.totalDays, 597)
	}

	func testSortUsesNextOccurrenceRatherThanOriginalYear() {
		let items = [entry("2020.12.31", index: 1), entry("2017.7.14", index: 2), entry("5.15", index: 3)]
		let sorted = MemorialDayCalculator(timeZone: timeZone).sortedOccurrences(for: items, on: date(2026, 5, 15))
		XCTAssertEqual(sorted.map(\.entry.index), [3, 2, 1])
	}

	func testDayDistanceDoesNotUseTwentyFourHourIntervalsAcrossDaylightSaving() throws {
		let losAngeles = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
		let now = date(2026, 3, 8, hour: 23, timeZone: losAngeles)
		let result = try XCTUnwrap(MemorialDayCalculator(timeZone: losAngeles).occurrence(of: entry("2026.3.7,3.9"), on: now))
		XCTAssertEqual(result.daysUntilNext, 1)
		XCTAssertEqual(result.totalDays, 1)
	}

	@MainActor
	func testViewModelInitialLoadDoesNotFetchAgainButUpdatesDayOnReturn() async throws {
		var now = date(2026, 5, 14)
		let service = MemorialDayMockService(result: .success([entry("5.15")]))
		let viewModel = MemorialDayViewModel(now: { now }, timeZone: { self.timeZone })
		await viewModel.loadIfNeeded(using: service)
		XCTAssertEqual(viewModel.occurrences.first?.daysUntilNext, 1)
		now = date(2026, 5, 15)
		await viewModel.loadIfNeeded(using: service)
		XCTAssertEqual(service.fetchCount, 1)
		XCTAssertEqual(viewModel.occurrences.first?.daysUntilNext, 0)
		XCTAssertFalse(viewModel.isLoading)
	}

	@MainActor
	func testViewModelRetryRecoversAndFailedRefreshKeepsExistingData() async {
		let service = MemorialDayMockService(result: .failure(URLError(.notConnectedToInternet)))
		let viewModel = MemorialDayViewModel()
		await viewModel.loadIfNeeded(using: service)
		XCTAssertNotNil(viewModel.errorMessage)
		XCTAssertFalse(viewModel.hasLoaded)
		service.result = .success([entry("5.15")])
		await viewModel.load(using: service)
		XCTAssertNil(viewModel.errorMessage)
		XCTAssertEqual(viewModel.entries.count, 1)
		service.result = .failure(MemorialDayServiceError.httpStatus(503))
		await viewModel.load(using: service)
		XCTAssertNotNil(viewModel.errorMessage)
		XCTAssertEqual(viewModel.entries.count, 1)
		XCTAssertFalse(viewModel.isLoading)
	}

	@MainActor
	func testEmptySuccessfulResponseDoesNotLoadRepeatedly() async {
		let service = MemorialDayMockService(result: .success([]))
		let viewModel = MemorialDayViewModel()
		await viewModel.loadIfNeeded(using: service)
		await viewModel.loadIfNeeded(using: service)
		XCTAssertTrue(viewModel.hasLoaded)
		XCTAssertEqual(service.fetchCount, 1)
	}

	func testServiceRejectsHTTPFailureEvenWhenBodyIsValidJSON() async throws {
		let host = "memorial-\(UUID().uuidString).invalid"
		MemorialDayURLProtocol.register(host: host, status: 503, body: Data("[]".utf8))
		defer { MemorialDayURLProtocol.unregister(host: host) }
		let configuration = URLSessionConfiguration.ephemeral
		configuration.protocolClasses = [MemorialDayURLProtocol.self]
		let session = URLSession(configuration: configuration)
		defer { session.invalidateAndCancel() }
		let service = MemorialDayService(session: session, url: URL(string: "https://\(host)/days.json")!)
		do {
			_ = try await service.fetchMemorialDays()
			XCTFail("Expected HTTP error")
		} catch {
			XCTAssertEqual(error as? MemorialDayServiceError, .httpStatus(503))
		}
	}
}

private final class MemorialDayMockService: MemorialDayServiceProtocol {
	var result: Result<[MemorialDayEntry], Error>
	private(set) var fetchCount = 0
	init(result: Result<[MemorialDayEntry], Error>) { self.result = result }
	func fetchMemorialDays() async throws -> [MemorialDayEntry] {
		fetchCount += 1
		return try result.get()
	}
}

private final class MemorialDayURLProtocol: URLProtocol {
	private static let lock = NSLock()
	private static var responses: [String: (status: Int, body: Data)] = [:]

	static func register(host: String, status: Int, body: Data) {
		lock.lock()
		responses[host.lowercased()] = (status, body)
		lock.unlock()
	}

	static func unregister(host: String) {
		lock.lock()
		responses[host.lowercased()] = nil
		lock.unlock()
	}

	override class func canInit(with request: URLRequest) -> Bool { true }
	override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
	override func startLoading() {
		Self.lock.lock()
		let result = Self.responses[request.url?.host?.lowercased() ?? ""]
		Self.lock.unlock()
		guard let result, let url = request.url,
			  let response = HTTPURLResponse(url: url, statusCode: result.status, httpVersion: nil, headerFields: nil) else {
			client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
			return
		}
		client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
		client?.urlProtocol(self, didLoad: result.body)
		client?.urlProtocolDidFinishLoading(self)
	}
	override func stopLoading() {}
}
