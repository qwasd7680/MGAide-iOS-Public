import XCTest
import UIKit
@testable import MGAide

final class PerformanceBenchmarkTests: XCTestCase {

    private func measureMs(_ label: String, iterations: Int = 1, _ block: () -> Void) -> Double {
        block() // warmup
        let start = CFAbsoluteTimeGetCurrent()
        for _ in 0..<iterations { block() }
        let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        print(String(format: "[BENCH] %-42@ : %8.3f ms (%d iters)", label as NSString, ms, iterations))
        return ms
    }

    func testBench_AlbumPaletteExtraction() {
        let size = CGSize(width: 1000, height: 1000)
        func makeImage(shift: CGFloat) -> UIImage {
            UIGraphicsImageRenderer(size: size).image { ctx in
                for i in 0..<10 {
                    UIColor(hue: (CGFloat(i) / 10 + shift).truncatingRemainder(dividingBy: 1), saturation: 0.75, brightness: 0.8, alpha: 1).setFill()
                    ctx.fill(CGRect(x: CGFloat(i) * 100, y: 0, width: 100, height: 1000))
                }
            }
        }
        // Cold (uncached) extraction: distinct UIImage instances so NSCache misses every iteration.
        let coldImages = (0..<20).map { makeImage(shift: CGFloat($0) * 0.037) }
        var coldIdx = 0
        let coldStart = CFAbsoluteTimeGetCurrent()
        for img in coldImages {
            _ = AlbumPalette.flowingColors(from: img, isDark: true)
            coldIdx += 1
        }
        let coldMs = (CFAbsoluteTimeGetCurrent() - coldStart) * 1000.0
        print(String(format: "[BENCH] %-42@ : %8.3f ms (%d iters)", "AlbumPalette.flowingColors COLD" as NSString, coldMs, coldIdx))

        // Warm (cached) extraction: repeated lookup on same UIImage.
        let warmImg = makeImage(shift: 0)
        let warmMs = measureMs("AlbumPalette.flowingColors WARM", iterations: 20) {
            _ = AlbumPalette.flowingColors(from: warmImg, isDark: true)
        }
        XCTAssertGreaterThan(coldMs, 0)
        XCTAssertGreaterThan(warmMs, 0)
    }

    func testBench_LRCParseAndBinarySearch() {
        var lines: [String] = []
        lines.reserveCapacity(600)
        for i in 0..<300 {
            let m = i / 60, s = i % 60
            let ts = String(format: "%02d:%02d.00", m, s)
            lines.append("[\(ts)]<\(ts)>Hello <\(ts)>world <\(ts)>lyrics <\(ts)>line \(i)")
            lines.append("[\(ts)]中文翻译第 \(i) 行")
        }
        let raw = lines.joined(separator: "\n")
        var parsed: [LRCLine] = []
        let parseMs = measureMs("LRCParser.parse(600 enhanced lines)", iterations: 20) {
            parsed = LRCParser.parse(content: raw)
        }
        XCTAssertEqual(parsed.count, 300)
        XCTAssertGreaterThan(parseMs, 0)
    }

    @MainActor
    func testBench_ListeningTimeDateKeyAndFormat() {
        let dates = (0..<2000).map { Date(timeIntervalSince1970: 1_700_000_000 + Double($0) * 3600) }
        let keyMs = measureMs("ListeningTimeService.dateKey(2000 dates)", iterations: 10) {
            var count = 0
            for d in dates { count += ListeningTimeService.dateKey(d).count }
            XCTAssertEqual(count, 20000)
        }
        let locale = Locale(identifier: "zh-Hans")
        let fmtMs = measureMs("ListeningTimeService.formatDuration(2000)", iterations: 1) {
            var total = 0
            for i in 0..<2000 { total += ListeningTimeService.formatDuration(Double(i * 67), locale: locale).count }
            XCTAssertGreaterThan(total, 0)
        }
        XCTAssertGreaterThan(keyMs + fmtMs, 0)
    }

    func testBench_AppLanguageTextLookup() {
        let lang = AppLanguage.simplifiedChinese
        let ms = measureMs("AppLanguage.text(5000 lookups)", iterations: 1) {
            var n = 0
            for _ in 0..<5000 { n += lang.text("设置").count }
            XCTAssertGreaterThan(n, 0)
        }
        XCTAssertGreaterThan(ms, 0)
    }

    func testBench_MusicWidgetLyricLookup() {
        let lyrics = (0..<500).map { MusicWidgetSnapshot.Lyric(position: Double($0) * 0.5, text: "Line \($0)") }
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let snap = MusicWidgetSnapshot(title: "S", artist: "A", capturedAt: base, position: 0, duration: 300, isPlaying: true, lyrics: lyrics)
        let ms = measureMs("MusicWidgetSnapshot.lyric(20000 queries)", iterations: 1) {
            var n = 0
            for i in 0..<20000 {
                if let t = snap.lyric(at: base.addingTimeInterval(Double(i % 250))) { n += t.count }
            }
            XCTAssertGreaterThan(n, 0)
        }
        XCTAssertGreaterThan(ms, 0)
    }

    func testBench_TrackCommentSources() {
        let item = MusicItem(index: 1, title: "T", cover: "", down: "", url: "https://a.mp3", lyrics: "",
                             date: "2026.1.1", year: "2026", bvId: "BV1xx411c7mD",
                             bvLink: "https://www.bilibili.com/video/BV1xx411c7mD",
                             artist: "Hanser", tag: nil,
                             neteaseLink: "https://music.163.com/#/song?id=186016")
        let ms = measureMs("TrackCommentSource.sources(5000)", iterations: 1) {
            var c = 0
            for _ in 0..<5000 { c += TrackCommentSource.sources(for: item).count }
            XCTAssertEqual(c, 10000)
        }
        XCTAssertGreaterThan(ms, 0)
    }

    @MainActor
    func testBench_DiagnosticLoggerSanitization() {
        let logger = DiagnosticLogger.shared
        let ms = measureMs("DiagnosticLogger.record(500 events)", iterations: 1) {
            for i in 0..<500 {
                logger.record(.networkRequest, level: .warning,
                              metadata: .init(url: URL(string: "https://content.example.com/file/\(i)"),
                                              statusCode: 503, duration: 0.042))
            }
        }
        XCTAssertGreaterThan(ms, 0)
    }
}
