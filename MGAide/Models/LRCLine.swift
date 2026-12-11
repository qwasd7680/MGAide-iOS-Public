import Foundation

struct LRCLine: Identifiable, Equatable {
	let id = UUID(); let timeInSeconds: Double; let text: String; let translationText: String?
	var words: [LRCWord] = []; var hasPreciseTiming = false

	var formattedTime: String {
		guard timeInSeconds.isFinite, timeInSeconds >= 0 else { return "00:00" }
		let total = Int(timeInSeconds); return String(format: "%02d:%02d", total / 60, total % 60)
	}
}

struct LRCWord: Hashable {
	let text: String; let startTime, endTime: Double

	func progress(at time: Double) -> Double {
		guard time.isFinite else { return 0 }
		guard endTime > startTime else { return time >= startTime ? 1 : 0 }
		return min(max((time - startTime) / (endTime - startTime), 0), 1)
	}
}

class LRCParser {
	private static let bilingualSeparators = ["\u{2009}", "\u{202F}", "\u{200A}", "\u{00A0}", "\u{3000}", "\t"]

	@inline(__always)
	static func currentLineIndex(at time: Double, in lines: [LRCLine]) -> Int {
		guard time.isFinite else { return -1 }
		var low = 0, high = lines.count
		while low < high { let mid = (low + high) >> 1; if lines[mid].timeInSeconds <= time { low = mid + 1 } else { high = mid } }
		return low - 1
	}

	static func parse(content: String) -> [LRCLine] {
		var rawLines: [RawLRCLine] = []; rawLines.reserveCapacity(64); var offsetSeconds: Double = 0
		content.enumerateLines { line, _ in
			if let offset = parseOffset(from: line) { offsetSeconds = offset } else { parseLine(line, into: &rawLines) }
		}
		var merged = mergeTranslations(rawLines, offsetSeconds: offsetSeconds)
		for i in merged.indices {
			let lineStart = merged[i].timeInSeconds, nextTime = i + 1 < merged.count ? merged[i + 1].timeInSeconds : lineStart + 8
			var expanded: [LRCWord] = []; expanded.reserveCapacity(merged[i].text.count)
			if merged[i].words.isEmpty {
				appendCharacterTimings(text: merged[i].text, start: lineStart, end: min(nextTime, lineStart + max(0.4, Double(merged[i].text.count) * 0.25 + 0.4)), into: &expanded)
			} else {
				let src = merged[i].words
				for wi in src.indices {
					let w = src[wi], end = wi + 1 < src.count ? src[wi + 1].startTime : min(nextTime, w.startTime + max(0.25, Double(w.text.count) * 0.25))
					appendCharacterTimings(text: w.text, start: w.startTime, end: max(w.startTime, end), into: &expanded)
				}
			}
			merged[i].words = expanded
		}
		return merged
	}

	private static func appendCharacterTimings(text: String, start: Double, end: Double, into out: inout [LRCWord]) {
		let count = text.count; guard count > 0 else { return }
		let step = max(0, end - start) / Double(count)
		for (i, ch) in text.enumerated() { out.append(LRCWord(text: String(ch), startTime: start + Double(i) * step, endTime: start + Double(i + 1) * step)) }
	}

	/// Zero-copy UTF-8 scanner for `[mm:ss.xx]` or `<mm:ss.xx>`.
	@inline(__always)
	private static func scanTimestamp(in utf8: String.UTF8View, from start: String.UTF8View.Index, open: UInt8, close: UInt8) -> (Double, String.UTF8View.Index)? {
		let end = utf8.endIndex; guard start < end, utf8[start] == open else { return nil }
		var i = utf8.index(after: start)
		@inline(__always) func digits(_ limit: Int) -> (Int, Int) {
			var v = 0, n = 0
			while i < end, utf8[i] >= 48 && utf8[i] <= 57, n < limit { v = v * 10 + Int(utf8[i] - 48); n += 1; i = utf8.index(after: i) }
			return (v, n)
		}
		let (mv, mc) = digits(2); guard mc >= 1, i < end, utf8[i] == 58 else { return nil }; i = utf8.index(after: i)
		let (sv, sc) = digits(2); guard sc == 2, sv < 60, i < end else { return nil }
		var frac: Double = 0
		if utf8[i] == 46 || utf8[i] == 58 {
			i = utf8.index(after: i)
			let (fv, fc) = digits(3); guard fc >= 1, i < end else { return nil }
			frac = Double(fv) / (fc == 1 ? 10 : fc == 2 ? 100 : 1000)
		}
		guard i < end, utf8[i] == close else { return nil }
		return (Double(mv * 60 + sv) + frac, utf8.index(after: i))
	}

	private static func parseWords(_ text: String) -> (text: String, words: [LRCWord]) {
		let utf8 = text.utf8; guard utf8.contains(60) else { return (text, []) }
		var matches: [(Double, String.UTF8View.Index, String.UTF8View.Index)] = [], i = utf8.startIndex, end = utf8.endIndex
		while i < end {
			if utf8[i] == 60, let (t, next) = scanTimestamp(in: utf8, from: i, open: 60, close: 62) { matches.append((t, i, next)); i = next }
			else { i = utf8.index(after: i) }
		}
		guard !matches.isEmpty else { return (text, []) }
		var words: [LRCWord] = []; words.reserveCapacity(matches.count)
		var prev = -Double.infinity, valid = true, clean = ""; clean.reserveCapacity(utf8.count)
		let prefix = String(text[..<matches[0].1]); clean.append(prefix)
		for idx in matches.indices {
			let (t, _, tagEnd) = matches[idx]; if t < prev { valid = false }; prev = t
			let seg = String(text[tagEnd..<(idx + 1 < matches.count ? matches[idx + 1].1 : end)])
			clean.append(seg); if valid { words.append(LRCWord(text: seg, startTime: t, endTime: t)) }
		}
		return (clean, (valid && prefix.isEmpty) ? words : [])
	}

	private static func parseLine(_ rawLine: String, into out: inout [RawLRCLine]) {
		let utf8 = rawLine.utf8; var i = utf8.startIndex; let end = utf8.endIndex
		while i < end {
			if utf8[i] == 0xEF, let i1 = utf8.index(i, offsetBy: 1, limitedBy: end), i1 < end, utf8[i1] == 0xBB,
			   let i2 = utf8.index(i1, offsetBy: 1, limitedBy: end), i2 < end, utf8[i2] == 0xBF { i = utf8.index(after: i2) }
			else if utf8[i] == 32 || utf8[i] == 9 || utf8[i] == 13 || utf8[i] == 10 { i = utf8.index(after: i) }
			else { break }
		}
		var times: [Double] = []
		while i < end, utf8[i] == 91, let (t, next) = scanTimestamp(in: utf8, from: i, open: 91, close: 93) { times.append(t); i = next }
		guard let anchor = times.min() else { return }
		let lyric = String(rawLine[i...]).trimmingCharacters(in: .whitespacesAndNewlines); guard !lyric.isEmpty else { return }
		let (main, tr) = splitBilingualText(lyric), timed = parseWords(main)
		guard !timed.text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
		let cleanTr = tr.map { parseWords($0).text }
		for t in times {
			let d = t - anchor
			let shifted = d == 0 ? timed.words : timed.words.map { LRCWord(text: $0.text, startTime: max(0, $0.startTime + d), endTime: max(0, $0.endTime + d)) }
			out.append(RawLRCLine(timeInSeconds: t, text: timed.text, translationText: cleanTr, words: shifted))
		}
	}

	private static func mergeTranslations(_ lines: [RawLRCLine], offsetSeconds: Double) -> [LRCLine] {
		guard !lines.isEmpty else { return [] }
		let sorted = lines.indices.sorted { let a = lines[$0].timeInSeconds, b = lines[$1].timeInSeconds; return a == b ? $0 < $1 : a < b }
		@inline(__always) func off(_ t: Double) -> Double { max(0, t + offsetSeconds) }
		@inline(__always) func make(_ r: RawLRCLine) -> LRCLine {
			let w = offsetSeconds == 0 ? r.words : r.words.map { LRCWord(text: $0.text, startTime: off($0.startTime), endTime: off($0.endTime)) }
			return LRCLine(timeInSeconds: off(r.timeInSeconds), text: r.text, translationText: r.translationText, words: w, hasPreciseTiming: !r.words.isEmpty)
		}
		var merged: [LRCLine] = []; merged.reserveCapacity(sorted.count)
		var curRawTime = lines[sorted[0]].timeInSeconds, cur = make(lines[sorted[0]])
		for idx in sorted.dropFirst() {
			let line = lines[idx]
			if abs(line.timeInSeconds - curRawTime) < 0.001 {
				if cur.translationText == nil { cur = LRCLine(timeInSeconds: cur.timeInSeconds, text: cur.text, translationText: line.translationText ?? line.text, words: cur.words, hasPreciseTiming: cur.hasPreciseTiming) }
				else if cur.translationText != line.translationText { merged.append(cur); cur = make(line) }
			} else { curRawTime = line.timeInSeconds; merged.append(cur); cur = make(line) }
		}
		merged.append(cur); return merged
	}

	private static func parseOffset(from rawLine: String) -> Double? {
		let s = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
		guard s.count > 9, s.first == "[", s.last == "]" else { return nil }
		let inner = s.dropFirst().dropLast()
		guard inner.prefix(7).lowercased() == "offset:", let ms = Int(inner.dropFirst(7)) else { return nil }
		return Double(ms) / 1000.0
	}

	private static func splitBilingualText(_ text: String) -> (String, String?) {
		let utf8 = text.utf8; var i = utf8.startIndex; let end = utf8.endIndex
		var found: (String.UTF8View.Index, String.UTF8View.Index)?
		while i < end {
			let b = utf8[i], n1 = utf8.index(after: i)
			if b == 0x09 { found = (i, n1); break }
			if b == 0xC2, n1 < end, utf8[n1] == 0xA0 { found = (i, utf8.index(after: n1)); break }
			if (b == 0xE2 || b == 0xE3), n1 < end, utf8[n1] == 0x80 {
				let n2 = utf8.index(after: n1)
				if n2 < end, (b == 0xE3 ? utf8[n2] == 0x80 : utf8[n2] == 0x89 || utf8[n2] == 0x8A || utf8[n2] == 0xAF) { found = (i, utf8.index(after: n2)); break }
			}
			i = n1
		}
		guard let (s, e) = found else { return (text, nil) }
		func splitAt(_ lo: String.Index, _ hi: String.Index) -> (String, String)? {
			let l = String(text[..<lo]).trimmingCharacters(in: .whitespacesAndNewlines), r = String(text[hi...]).trimmingCharacters(in: .whitespacesAndNewlines)
			return (!l.isEmpty && !r.isEmpty) ? (l, r) : nil
		}
		if let pair = splitAt(s, e) { return pair }
		for sep in bilingualSeparators { if let r = text.range(of: sep), let pair = splitAt(r.lowerBound, r.upperBound) { return pair } }
		return (text, nil)
	}
}

private struct RawLRCLine { let timeInSeconds: Double; let text: String; let translationText: String?; let words: [LRCWord] }
