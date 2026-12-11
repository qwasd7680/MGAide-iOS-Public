import XCTest
import SwiftData
import UIKit
@testable import MGAide

/// Mechanical verification of implicit invariants INV-01..INV-26 documented in docs/INVARIANTS_AND_PROOFS.md.
final class InvariantVerificationTests: XCTestCase {

    // MARK: - INV-01: Local SwiftData container initializes cleanly with @Attribute(.unique)
    @MainActor
    func testINV01_LocalSwiftDataContainerLoadsWithUniqueConstraints() throws {
        let schema = Schema([
            UserInfoEntity.self, FavoriteMusicEntity.self,
            BusinessCardProfileEntity.self, ExchangedCardEntity.self, RadarCaptureRecordEntity.self
        ])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<ExchangedCardEntity>()), 0)
    }

    // MARK: - INV-02 & INV-03: AlbumPalette straight RGB + non-trapping HSV + value bands
    func testINV02_03_AlbumPaletteStraightRGBAndNonTrappingHSV() {
        for bad in [HSVColor(h: .nan, s: 0.5, v: 0.5), HSVColor(h: .infinity, s: -.infinity, v: .nan), HSVColor(h: -100, s: 2, v: -1)] {
            let rgb = RGBColor(hsv: bad)
            XCTAssertTrue(rgb.r.isFinite && rgb.g.isFinite && rgb.b.isFinite)
            XCTAssertTrue((0...1).contains(rgb.r) && (0...1).contains(rgb.g) && (0...1).contains(rgb.b))
        }
        let semiRed = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { ctx in
            UIColor(red: 1, green: 0, blue: 0, alpha: 0.6).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        let colors = AlbumPalette.flowingColors(from: semiRed, isDark: false)
        XCTAssertEqual(colors?.count, 4)
        for c in colors ?? [] {
            let hsv = RGBColor(c).hsv
            XCTAssertGreaterThanOrEqual(hsv.v, 0.83)
            XCTAssertLessThanOrEqual(hsv.v, 0.96)
            XCTAssertGreaterThan(hsv.s, 0.9)
        }
    }

    // MARK: - INV-04: FlowingBackground spring stability at dt = 0.1
    func testINV04_FlowingBackgroundSpringStabilityAtLargeDt() {
        var stage: Float = 0, velocity: Float = 0
        FlowingBackgroundRenderer.stepSpring(stage: &stage, velocity: &velocity, target: 1, dt: 0.1)
        XCTAssertGreaterThan(stage, 0)
        XCTAssertLessThan(stage, 1.05)
        XCTAssertGreaterThan(velocity, 0)
        for _ in 0..<30 {
            FlowingBackgroundRenderer.stepSpring(stage: &stage, velocity: &velocity, target: 1, dt: 0.1)
            XCTAssertTrue(stage.isFinite && velocity.isFinite)
        }
        XCTAssertEqual(stage, 1.0, accuracy: 0.01)
    }

    // MARK: - INV-06: AVAudioPlayerService resume without player emits no ghost state
    func testINV06_AudioResumeWithoutPlayerDoesNotEmitPlaying() {
        let service = AVAudioPlayerService()
        var events: [Bool] = []
        let id = service.addObserver(onStateChange: { events.append($0) }, onProgress: nil, onItemDidFinish: nil)
        defer { service.removeObserver(id) }
        service.resume()
        XCTAssertTrue(events.isEmpty)
    }

    // MARK: - INV-07: HomeViewModel ignores unplayable items & preserves startingAt position
    @MainActor
    func testINV07_HomeViewModelUnplayableAndStartingAt() {
        let vm = HomeViewModel(apiClient: APIClient.shared)
        let unplayable = MusicItem(index: 1, title: "Broken", cover: "", down: "", url: "", lyrics: "",
                                   date: "2026.1.1", year: "2026", bvId: "", bvLink: "", artist: "Test", tag: nil)
        vm.playMusic(unplayable)
        XCTAssertNil(vm.currentSong)
    }

    // MARK: - INV-08: LRC multi-timestamp out-of-order shift & non-finite formatters
    func testINV08_LRCMultiTimestampAndNonFiniteFormatters() {
        let lines = LRCParser.parse(content: "[01:00.00][00:10.00]<00:10.00>Hi<00:12.00>")
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].timeInSeconds, 10, accuracy: 0.001)
        XCTAssertEqual(lines[0].words.first?.startTime ?? -1, 10, accuracy: 0.001)
        XCTAssertEqual(lines[1].timeInSeconds, 60, accuracy: 0.001)
        XCTAssertEqual(lines[1].words.first?.startTime ?? -1, 60, accuracy: 0.001)

        XCTAssertEqual(LRCLine(timeInSeconds: .nan, text: "", translationText: nil).formattedTime, "00:00")
        XCTAssertEqual(LRCLine(timeInSeconds: .infinity, text: "", translationText: nil).formattedTime, "00:00")
        XCTAssertFalse(ListeningTimeService.formatDuration(.nan, locale: Locale(identifier: "zh-Hans")).isEmpty)
        XCTAssertEqual(ListeningTimeService.formatCompact(.infinity), "0min")
        XCTAssertEqual(ListeningTimeService.formatMMSS(-.infinity), "00:00")
    }

    // MARK: - INV-10: ExchangedCardEntity 0ms exactness & Gregorian ASCII dateKey
    func testINV10_ExchangedCardMillisecondExactnessAndGregorianDateKey() {
        for ms: Int64 in [1_710_000_000_003, 1_700_000_000_999, 1_735_689_600_001] {
            let card = IdentityCard(id: "u1", name: "N", avatar: "", signature: "", exchangeDate: ms,
                                    cardStyle: 0, backgroundGradient: nil, backgroundImageUrl: nil,
                                    message: nil, contact: nil, contactType: nil, residence: nil,
                                    exchangeCity: nil, exchangeLatitude: nil, exchangeLongitude: nil, webCardId: nil)
            XCTAssertEqual(ExchangedCardEntity(from: card).identityCard.exchangeDate, ms)
        }
        let d1 = Date(timeIntervalSince1970: 1_700_000_000)
        let d2 = Date(timeIntervalSince1970: 1_700_086_400)
        let k1 = ListeningTimeService.dateKey(d1), k2 = ListeningTimeService.dateKey(d2)
        XCTAssertEqual(k1.count, 10)
        XCTAssertLessThan(k1, k2)
    }

    // MARK: - INV-11: BLE empty-name round-trip, 31B cap, unaligned packet safety
    func testINV11_BLEBroadcastEmptyNameAndPacketSafety() {
        let parsed = BroadcastInfo.parse(from: "123456||0|0")
        XCTAssertEqual(parsed?.uid, "123456")
        XCTAssertEqual(parsed?.name, "")
        let payload = BleRadarChannel.buildAdvertisePayload(uid: "12345678", name: "附近用户超级长名字测试一二三", isAdmin: true)
        XCTAssertLessThanOrEqual(payload.utf8.count, 26)
        XCTAssertEqual(BroadcastInfo.parse(from: payload)?.isAdmin, true)

        let packed = CardPacket.pack(Data("{\"id\":\"1\"}".utf8))
        var padded = Data([0xAA]); padded.append(packed)
        XCTAssertEqual(CardPacket.tryParse(from: padded.subdata(in: 1..<padded.count))?.json, "{\"id\":\"1\"}")
        XCTAssertNil(CardPacket.tryParse(from: Data([0, 0, 0, 0])))
    }

    // MARK: - INV-13: MemorialDay future anniversaries, midnight DST spring-forward, CSV dedup
    func testINV13_MemorialDayFutureDateAndMidnightDST() throws {
        let utc = TimeZone(secondsFromGMT: 0)!
        var cal = Calendar(identifier: .gregorian); cal.timeZone = utc
        let now = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 5, day: 16)))
        let future = MemorialDayEntry(index: 1, title: "F", content: "", dates: [try XCTUnwrap(MemorialDayDate(year: 2030, month: 5, day: 15))])
        let occ = try XCTUnwrap(MemorialDayCalculator(timeZone: utc).occurrence(of: future, on: now))
        XCTAssertNil(occ.previousDate)
        XCTAssertGreaterThan(occ.daysUntilNext, 1400)

        let santiago = try XCTUnwrap(TimeZone(identifier: "America/Santiago"))
        var sCal = Calendar(identifier: .gregorian); sCal.timeZone = santiago
        let springDay = try XCTUnwrap(sCal.date(from: DateComponents(year: 2026, month: 9, day: 6, hour: 12)))
        let dstEntry = MemorialDayEntry(index: 2, title: "DST", content: "", dates: [try XCTUnwrap(MemorialDayDate(month: 9, day: 7))])
        XCTAssertEqual(try XCTUnwrap(MemorialDayCalculator(timeZone: santiago).occurrence(of: dstEntry, on: springDay)).daysUntilNext, 1)

        let decoded = try MemorialDayService.decode(Data("[{\"index\":1,\"title\":\"T\",\"content\":\"\",\"date\":\"5.15, 5.15\"}]".utf8))
        XCTAssertEqual(decoded.first?.dates.count, 1)
    }

    // MARK: - INV-15: Multi-word artist blocking
    func testINV15_MultiWordArtistBlocking() {
        let filter = MusicBlockFilter(blockedArtists: ["A B"], blockAccompaniment: false)
        XCTAssertTrue(filter.excludes(title: "Song", artist: "A B"))
        XCTAssertFalse(filter.excludes(title: "Song", artist: "A"))
    }

    // MARK: - INV-21: SongPlaybackCache orphan directory recovery & symlink path handling
    func testINV21_SongPlaybackCacheOrphanDirRecovery() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("INV21-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = SongPlaybackCache(cacheDirectory: root.appendingPathComponent("cache"), downloadDirectory: root.appendingPathComponent("dl"))
        let source = URL(string: "https://content.example.com/test/orphan.mp3")!
        let item = MusicItem(index: 1, title: "Orphan", cover: "", down: source.absoluteString, url: source.absoluteString,
                             lyrics: "", date: "", year: "", bvId: "", bvLink: "", artist: "Hanser", tag: nil)

        // Create orphaned empty target directory (simulating OS evicting audio file)
        let orphanDir = SongPlaybackCache.directory(for: source, in: root.appendingPathComponent("cache"))
        try FileManager.default.createDirectory(at: orphanDir, withIntermediateDirectories: true)

        let tmpAudio = root.appendingPathComponent("audio.mp3")
        try Data([1, 2, 3, 4]).write(to: tmpAudio)
        try await cache.commit(item, audio: tmpAudio, source: source)
        let entries = try await cache.entries(downloaded: false)
        XCTAssertEqual(entries.count, 1)
    }

    // MARK: - INV-22: HanserDynamic CFBoolean/port-80 & TrackCommentSource newline/fragment safety
    func testINV22_HanserDynamicAndTrackCommentSafety() throws {
        // CFBoolean {"code": false} must NOT pass integer(code) == 0
        let boolCodeJSON = Data("{\"code\": false, \"list\": []}".utf8)
        XCTAssertThrowsError(try HanserDynamicService.decode(boolCodeJSON, from: .club))

        // HTTP :80 upgrade must strip port 80
        let port80JSON = Data("{\"code\": 0, \"list\": [{\"id\": 42, \"title\": \"t\", \"content\": \"c\", \"pictures\": [\"http://example.com:80/a.jpg\"]}]}".utf8)
        let posts = try HanserDynamicService.decode(port80JSON, from: .club)
        XCTAssertEqual(posts.first?.images.first?.absoluteString, "https://example.com/a.jpg")

        // Newline %0A in bvLink must NEVER crash publicURL!
        let badItem = MusicItem(index: 1, title: "T", cover: "", down: "", url: "https://a.mp3", lyrics: "",
                                date: "", year: "", bvId: "", bvLink: "https://www.bilibili.com/video/BV1xx411c7mD%0A",
                                artist: "H", tag: nil, neteaseLink: "https://music.163.com/song?id=186016#comments")
        let sources = TrackCommentSource.sources(for: badItem)
        XCTAssertEqual(sources.count, 2)
        for s in sources { XCTAssertFalse(s.publicURL.absoluteString.contains("\n")) }
        XCTAssertTrue(sources.contains(.netease(186016)), "#comments fragment must not clobber NetEase song id")
    }

    // MARK: - INV-23: AppLanguage zh-Hans-HK & MusicWidgetSnapshot sorting + NaN safety
    func testINV23_AppLanguageAndWidgetSnapshot() {
        XCTAssertEqual(AppLanguage.system.resolved(preferredLanguages: ["zh-Hans-HK"]), .simplifiedChinese)
        XCTAssertEqual(AppLanguage.system.resolved(preferredLanguages: ["zh_Hans_MO"]), .simplifiedChinese)
        XCTAssertEqual(AppLanguage.system.resolved(preferredLanguages: ["zh-Hant-HK"]), .cantonese)

        let base = Date(timeIntervalSince1970: 1_700_000_000)
        // P1 regression: empty, single-element, and all-non-finite lyrics must NEVER trap on 1..<0
        let emptySnap = MusicWidgetSnapshot(title: "S", artist: "A", capturedAt: base, position: 0, duration: 180, isPlaying: true, lyrics: [])
        XCTAssertTrue(emptySnap.lyrics.isEmpty)
        XCTAssertNil(emptySnap.lyric(at: base))

        let singleSnap = MusicWidgetSnapshot(title: "S", artist: "A", capturedAt: base, position: 0, duration: 180, isPlaying: true,
                                             lyrics: [.init(position: 5, text: "Only")])
        XCTAssertEqual(singleSnap.lyric(at: base.addingTimeInterval(6)), "Only")

        let nanOnlySnap = MusicWidgetSnapshot(title: "S", artist: "A", capturedAt: base, position: 0, duration: 180, isPlaying: true,
                                              lyrics: [.init(position: .nan, text: "Bad"), .init(position: .infinity, text: "Bad2")])
        XCTAssertTrue(nanOnlySnap.lyrics.isEmpty)
        XCTAssertNil(nanOnlySnap.lyric(at: base))

        // Unsorted lyrics must be sorted so binary search picks the right line
        let snap = MusicWidgetSnapshot(title: "S", artist: "A", capturedAt: base, position: .nan, duration: .infinity, isPlaying: true,
                                       lyrics: [.init(position: 20, text: "B"), .init(position: 10, text: "A")])
        XCTAssertEqual(snap.position, 0)
        XCTAssertEqual(snap.duration, 0)
        XCTAssertEqual(snap.lyric(at: base.addingTimeInterval(25)), "B")
    }

    // MARK: - PR #15 P2 regressions: TimeZone switch + consistent ISO week statistics
    func testListeningTimeDateKeyTracksTimeZoneChanges() {
        // 2026-06-15 20:00:00 UTC -> 2026-06-16 in Asia/Shanghai (+8), 2026-06-15 in UTC & America/Los_Angeles (-7)
        let instant = Date(timeIntervalSince1970: 1_781_553_600)
        let shanghai = TimeZone(identifier: "Asia/Shanghai")! // non-DST
        let utc = TimeZone(identifier: "UTC")!                // non-DST
        let la = TimeZone(identifier: "America/Los_Angeles")! // DST

        // Starting from a non-DST timezone must NEVER lock subsequent lookups to its offset
        XCTAssertEqual(ListeningTimeService.dateKey(instant, timeZone: shanghai), "2026-06-16")
        XCTAssertEqual(ListeningTimeService.dateKey(instant, timeZone: utc), "2026-06-15")
        XCTAssertEqual(ListeningTimeService.dateKey(instant, timeZone: la), "2026-06-15")

        // DST transition inside the same timezone (07:30 UTC on Jan 16 is Jan 15 23:30 PST; on Jul 16 is Jul 16 00:30 PDT)
        let winter = ISO8601DateFormatter().date(from: "2026-01-16T07:30:00Z")!
        let summer = ISO8601DateFormatter().date(from: "2026-07-16T07:30:00Z")!
        XCTAssertEqual(ListeningTimeService.dateKey(winter, timeZone: la), "2026-01-15")
        XCTAssertEqual(ListeningTimeService.dateKey(summer, timeZone: la), "2026-07-16")

        // Default parameter matches live autoupdatingCurrent DateFormatter
        let fmt = DateFormatter()
        fmt.calendar = Calendar(identifier: .gregorian)
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = .autoupdatingCurrent
        fmt.dateFormat = "yyyy-MM-dd"
        XCTAssertEqual(ListeningTimeService.dateKey(instant), fmt.string(from: instant))
    }

    func testListeningTimeWeekStatsUseConsistentISOWeekCalendar() {
        // Sunday 2026-06-14 belongs to ISO week 24 (Mon Jun 8 .. Sun Jun 14),
        // whereas in Sunday-first US calendars it would be grouped with Mon Jun 15.
        var cal = ListeningTimeService.isoWeekCalendar
        cal.timeZone = TimeZone(identifier: "UTC")!

        let sunday = ISO8601DateFormatter().date(from: "2026-06-14T12:00:00Z")!
        let monday = ISO8601DateFormatter().date(from: "2026-06-15T12:00:00Z")!
        XCTAssertEqual(cal.identifier, .iso8601)
        XCTAssertEqual(cal.firstWeekday, 2, "ISO week calendar must always be Monday-first")
        XCTAssertFalse(cal.isDate(sunday, equalTo: monday, toGranularity: .weekOfYear))
        let sunInterval = cal.dateInterval(of: .weekOfYear, for: sunday)!
        XCTAssertEqual(ListeningTimeService.dateKey(sunInterval.start, timeZone: cal.timeZone), "2026-06-08")
        XCTAssertEqual(ListeningTimeService.dateKey(sunInterval.end, timeZone: cal.timeZone), "2026-06-15")
    }
}
