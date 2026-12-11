import XCTest
import SwiftData
@testable import MGAide

final class OfflineLibraryTests: XCTestCase {
    func testCacheSurvivesReopeningAndRemovingItPreservesDownload() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = root.appendingPathComponent("cache")
        let downloads = root.appendingPathComponent("downloads")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let service = SongPlaybackCache(cacheDirectory: cache, downloadDirectory: downloads)
        let source = try XCTUnwrap(URL(string: "https://example.com/track.mp3"))
        let song = MusicItem(index: 7, title: "Song", cover: "", down: source.absoluteString, url: source.absoluteString,
                             lyrics: "", date: "", year: "", bvId: "", bvLink: "", artist: "Artist", tag: nil)
        let staging = root.appendingPathComponent("test-audio")
        let audio = Data([1, 2, 3, 4])
        try audio.write(to: staging)
        try await service.commit(song, audio: staging, source: source)

        let reopened = SongPlaybackCache(cacheDirectory: cache, downloadDirectory: downloads)
        let cachedSongs = try await reopened.entries(downloaded: false)
        let entry = try XCTUnwrap(cachedSongs.first)
        XCTAssertEqual(entry.item.playbackKey, song.playbackKey)
        XCTAssertEqual(entry.bytes, 4)
        XCTAssertEqual(try Data(contentsOf: entry.file), audio)
        try await reopened.keepDownload(entry)
        try await reopened.remove([entry], downloaded: false)
        let remaining = try await reopened.entries(downloaded: false)
        XCTAssertTrue(remaining.isEmpty)
        let saved = try await reopened.entries(downloaded: true)
        let download = try XCTUnwrap(saved.first)
        XCTAssertEqual(download.item.playbackKey, song.playbackKey)
        XCTAssertEqual(download.item.title, song.title)
        XCTAssertEqual(try Data(contentsOf: download.file), audio)
    }

    func testLegacyDownloadWithoutMetadataUsesPlayableLocalURL() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("My track.mp3")
        try Data([1]).write(to: file)
        let service = SongPlaybackCache(cacheDirectory: root.appendingPathComponent("unused"), downloadDirectory: root)
        let result = try await service.entries(downloaded: true)
        let legacy = try XCTUnwrap(result.first)
        XCTAssertEqual(legacy.item.playbackURL, file)
        XCTAssertEqual(legacy.item.title, "My track")
    }

    @MainActor
    func testFavoritesSortingPinPersistenceAndBatchRemoval() throws {
        let store = try ModelContainer(for: FavoriteMusicEntity.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = store.mainContext
        func favorite(_ title: String, year: String, addedAt: TimeInterval) -> FavoriteMusicEntity {
            let song = MusicItem(index: 0, title: title, cover: "", down: "", url: "https://example.com/" + title,
                                 lyrics: "", date: year + ".01.01", year: year, bvId: title, bvLink: "", artist: "", tag: nil)
            let value = FavoriteMusicEntity(item: song, createdAt: Date(timeIntervalSince1970: addedAt))
            context.insert(value)
            return value
        }
        let alpha = favorite("Alpha", year: "2020", addedAt: 20)
        let beta = favorite("Beta", year: "2023", addedAt: 10)
        let gamma = favorite("Gamma", year: "2021", addedAt: 30)
        let all = [beta, gamma, alpha]
        try context.save()
        XCTAssertEqual(FavoriteSort.newest.sorted(all).map(\.title), ["Gamma", "Alpha", "Beta"])
        XCTAssertEqual(FavoriteSort.releaseNewest.sorted(all).map(\.title), ["Beta", "Gamma", "Alpha"])
        XCTAssertEqual(FavoriteSort.titleAscending.sorted(all).map(\.title), ["Alpha", "Beta", "Gamma"])

        var pins = FavoritePins(data: Data())
        pins.setPinned(true, for: [alpha, beta])
        var reopened = FavoritePins(data: pins.data)
        XCTAssertTrue(reopened.contains(alpha))
        XCTAssertFalse(reopened.contains(gamma))
        try FavoriteLibraryActions.remove([beta.musicKey, gamma.musicKey], from: all, in: context)
        let remaining = try context.fetch(FetchDescriptor<FavoriteMusicEntity>())
        reopened.retain(remaining)
        XCTAssertEqual(remaining.map(\.title), ["Alpha"])
        XCTAssertTrue(reopened.contains(alpha))
        let restored = favorite("Beta", year: "2023", addedAt: 40)
        XCTAssertFalse(reopened.contains(restored))
    }

    func testWidgetOrderPersistsEmptyLayoutAndIgnoresRemovedOrDuplicateWidgets() {
        XCTAssertEqual(MineWidget.decode("message,townStatus,offline,town,history,message,townOrders"), [.message, .offline, .history])
        XCTAssertEqual(MineWidget.decode(MineWidget.encode(MineWidget.initial)), MineWidget.initial)
        XCTAssertTrue(MineWidget.decode(MineWidget.encode([])).isEmpty)
    }
}
