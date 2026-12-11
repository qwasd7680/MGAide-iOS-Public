import Foundation
import CoreFoundation

actor LyricsService {
	static let shared = LyricsService()
	private var cache: [String: [LRCLine]] = [:]
	private let lyricDisplayAdvanceSeconds: Double = 0.12
	private let urlSession = URLSession.shared
	private let gb18030Encoding = String.Encoding(
		rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
	)

	func fetchLyrics(from urlString: String) async throws -> [LRCLine] {
		let start = ProcessInfo.processInfo.systemUptime
		var sourceURL: URL?
		var statusCode: Int?
		do {
			let normalized = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
			guard !normalized.isEmpty else { throw LyricsError.invalidURL }
			if let cached = cache[normalized] { return cached }
			guard let url = resolveURL(from: normalized) else { throw LyricsError.invalidURL }
			sourceURL = url
			let data: Data
			if url.isFileURL {
				data = try Data(contentsOf: url)
			} else {
				let (received, response) = try await urlSession.data(from: url)
				statusCode = (response as? HTTPURLResponse)?.statusCode
				guard let code = statusCode, (200...299).contains(code) else { throw LyricsError.fetchFailed("服务器返回异常") }
				data = received
			}
			try Task.checkCancellation()
			guard let content = decodeLyricsText(from: data) else { throw LyricsError.decodingFailed }
			let lyrics = LRCParser.parse(content: content)
			try Task.checkCancellation()
			if cache.count >= 32, let evictionKey = cache.keys.first { cache[evictionKey] = nil }
			cache[normalized] = lyrics
			DiagnosticLogger.shared.record(.lyricsLoaded, metadata: .init(url: url, statusCode: statusCode,
				duration: ProcessInfo.processInfo.systemUptime - start, count: lyrics.count, byteCount: data.count))
			return lyrics
		} catch {
			if !Task.isCancelled {
				DiagnosticLogger.shared.record(.lyricsFailed, level: .warning, metadata: .init(url: sourceURL,
					statusCode: statusCode, duration: ProcessInfo.processInfo.systemUptime - start, error: error))
			}
			throw error
		}
	}

	private func resolveURL(from raw: String) -> URL? {
		if raw.hasPrefix("/") { return URL(fileURLWithPath: raw) }
		if let url = URL(string: raw), url.scheme != nil { return url }
		if let encoded = raw.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed),
		   let url = URL(string: encoded), url.scheme != nil { return url }
		return URL(fileURLWithPath: raw)
	}

	private func decodeLyricsText(from data: Data) -> String? {
		for encoding: String.Encoding in [.utf8, .utf16, .utf16LittleEndian, .utf16BigEndian, gb18030Encoding, .ascii] {
			if let text = String(data: data, encoding: encoding) { return text }
		}
		return nil
	}

	nonisolated func findCurrentLyricIndex(for currentTime: Double, in lyrics: [LRCLine]) -> Int {
		LRCParser.currentLineIndex(at: currentTime + lyricDisplayAdvanceSeconds, in: lyrics)
	}

	func clearCache() { cache.removeAll() }
}

enum LyricsError: LocalizedError {
	case invalidURL, decodingFailed, fetchFailed(String)
	var errorDescription: String? {
		switch self {
		case .invalidURL: return "Invalid lyrics URL"
		case .decodingFailed: return "Failed to decode lyrics"
		case .fetchFailed(let message): return "Failed to fetch lyrics: \(message)"
		}
	}
}
