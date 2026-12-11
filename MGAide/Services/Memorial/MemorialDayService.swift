import Foundation

protocol MemorialDayServiceProtocol { func fetchMemorialDays() async throws -> [MemorialDayEntry] }

enum MemorialDayServiceError: LocalizedError, Equatable {
	case httpStatus(Int), invalidResponse
	var errorDescription: String? {
		if case .httpStatus(let status) = self { return "纪念日加载失败（HTTP \(status)），请稍后重试。" }
		return "纪念日数据暂时不可用，请稍后重试。"
	}
}

struct MemorialDayService: MemorialDayServiceProtocol {
	private let session: URLSession, url: URL?
	init(session: URLSession = .shared, url: URL? = nil) { self.session = session; self.url = url }
	func fetchMemorialDays() async throws -> [MemorialDayEntry] {
		var request = try url.map { URLRequest(url: $0, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 20) }
			?? ContentEndpoints.requireCurrent().request(for: .memorialDays, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 20)
		request.setValue("application/json", forHTTPHeaderField: "Accept")
		let (data, response) = try await session.data(for: request)
		guard let http = response as? HTTPURLResponse else { throw MemorialDayServiceError.invalidResponse }
		guard (200...299).contains(http.statusCode) else { throw MemorialDayServiceError.httpStatus(http.statusCode) }
		return try Self.decode(data)
	}
	static func decode(_ data: Data) throws -> [MemorialDayEntry] {
		guard let rows = try? JSONDecoder().decode([ResponseItem].self, from: data) else { throw MemorialDayServiceError.invalidResponse }
		var seen = Set<String>(); let entries = rows.compactMap(\.entry).filter { seen.insert($0.id).inserted }
		guard rows.isEmpty || !entries.isEmpty else { throw MemorialDayServiceError.invalidResponse }
		return entries
	}
	private struct ResponseItem: Decodable {
		let entry: MemorialDayEntry?
		private enum CodingKeys: String, CodingKey { case index, title, content, date }
		init(from decoder: Decoder) throws {
			guard let v = try? decoder.container(keyedBy: CodingKeys.self), let rawTitle = try? v.decode(String.self, forKey: .title),
				  let rawDate = try? v.decode(String.self, forKey: .date) else { entry = nil; return }
			let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
			var seenDates = Set<MemorialDayDate>(); let dates = rawDate.split(separator: ",").compactMap { MemorialDayDate.parse(String($0)) }.filter { seenDates.insert($0).inserted }
			guard !title.isEmpty, !dates.isEmpty else { entry = nil; return }
			let content = ((try? v.decode(String.self, forKey: .content)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
			entry = MemorialDayEntry(index: (try? v.decode(Int.self, forKey: .index)) ?? 0, title: title, content: content, dates: dates)
		}
	}
}
