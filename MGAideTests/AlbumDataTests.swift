import XCTest
@testable import MGAide

final class AlbumDataTests: XCTestCase {
	func testCloudAlbumDecodesSongsAndAllRelatedContent() throws {
		let albums = try decode(#"""
		[{"albumname":" 专辑 ","cover":"https://test.invalid/cover.jpg","time":"2025.10.3","tips":"说明",
		  "staff":"作曲：测试\n演唱：Hanser",
		  "songs":[{"index":4,"title":"曲目","artist":"Hanser","url":"https://test.invalid/song.mp3","tag":"原创"}],
		  "picture":{"picLink":[{"title":"特典","link":"https://test.invalid/bonus.png"}]},
		  "lyricBook":{"title":"电子歌词本","images":["https://test.invalid/page1.jpg",{"title":"第二页","url":"https://test.invalid/page2.jpg"}]},
		  "video":{"videoList":[{"title":"MV","bvId":"BVtest"}]}}]
		"""#)
		let album = try XCTUnwrap(albums.first)
		XCTAssertEqual(album.title, "专辑")
		XCTAssertEqual(album.releaseDate, "2025.10.3")
		XCTAssertEqual(album.songs.first?.cover, album.cover)
		XCTAssertEqual(album.songs.first?.down, "https://test.invalid/song.mp3")
		XCTAssertEqual(album.songs.first?.lyrics, "")
		XCTAssertEqual(album.songs.first?.tag, "原创")
		XCTAssertEqual(album.pictures.first?.title, "特典")
		XCTAssertEqual(album.lyricBookTitle, "电子歌词本")
		XCTAssertEqual(album.lyricBookImages.count, 2)
		XCTAssertEqual(URLComponents(url: album.videos[0].url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, "BVtest")
		XCTAssertEqual(album.staff, "作曲：测试\n演唱：Hanser")
	}

	func testLegacyEntriesGroupByCoverAndKeepTrackOrder() throws {
		let albums = try decode(#"""
		[{"title":"一抹憨色","cover":"https://test.invalid/a.jpg","artist":"Hanser","url":"https://test.invalid/1.mp3"},
		 {"title":"另一专辑","cover":"https://test.invalid/b.jpg","date":"2020","artist":"Singer","url":"https://test.invalid/2.mp3"},
		 {"title":"第二首","cover":"https://test.invalid/a.jpg","artist":"Hanser","url":"https://test.invalid/3.mp3"}]
		"""#)
		XCTAssertEqual(albums.map(\.title), ["一抹憨色", "另一专辑"])
		XCTAssertEqual(albums[0].songs.map(\.title), ["一抹憨色", "第二首"])
		XCTAssertEqual(albums[0].releaseDate, "2022年9月15日")
		XCTAssertEqual(albums[1].releaseDate, "2020")
	}

	func testOptionalSongFieldsAndDownloadOnlyPlayback() throws {
		let album = try XCTUnwrap(try decode(#"""
		[{"albumname":"专辑","cover":"https://test.invalid/c.jpg","songs":[
		 {"index":"8","title":"下载地址曲目","artist":null,"url":" ","down":"https://test.invalid/song.mp3"},
		 {"title":"暂无音源"}]}]
		"""#).first)
		XCTAssertEqual(album.songs[0].index, 8)
		XCTAssertEqual(album.songs[0].artist, "")
		XCTAssertEqual(album.songs[0].playbackURL?.absoluteString, "https://test.invalid/song.mp3")
		XCTAssertNil(album.songs[1].playbackURL)
	}

	func testSharedBilibiliIDDoesNotCollapseDifferentTracks() throws {
		let album = try XCTUnwrap(try decode(#"""
		[{"albumname":"专辑","cover":"https://test.invalid/c.jpg","songs":[
		 {"title":"上篇","bvId":"BVshared","url":"https://test.invalid/1.mp3"},
		 {"title":"下篇","bvId":"BVshared","url":"https://test.invalid/2.mp3"},
		 {"title":"重复","bvId":"BVshared","url":"https://test.invalid/1.mp3"}]}]
		"""#).first)
		XCTAssertEqual(album.songs.map(\.title), ["上篇", "下篇"])
		XCTAssertNotEqual(album.songs[0].playbackKey, album.songs[1].playbackKey)
	}

	func testFlexibleMediaFormatsRejectInvalidLinksAndUseLegacyVideoFallback() throws {
		let albums = try decode(#"""
		[{"albumname":"A","cover":"https://test.invalid/c.jpg","lyricBook":"https://test.invalid/book.jpg",
		 "picture":{"picLink":[null,42,"",{"url":"file:///private/file"},{"link":"https://test.invalid/bonus.jpg"}]},
		 "video":{"videoList":[],"title":"旧版视频","link":"https://test.invalid/video.mp4"}},
		 {"albumname":"B","cover":"https://test.invalid/b.jpg","lyricBook":["https://test.invalid/page.jpg"],
		 "picture":{"picLink":"https://test.invalid/single.jpg"}}]
		"""#)
		XCTAssertEqual(albums[0].lyricBookTitle, "歌词本")
		XCTAssertEqual(albums[0].lyricBookImages.count, 1)
		XCTAssertEqual(albums[0].pictures.count, 1)
		XCTAssertEqual(albums[0].videos.first?.title, "旧版视频")
		XCTAssertEqual(albums[1].lyricBookImages.count, 1)
		XCTAssertEqual(albums[1].pictures.count, 1)
	}

	func testBlockingHidesOnlyFullyBlockedAlbumsAndRestoresSongs() throws {
		let album = try XCTUnwrap(try decode(#"""
		[{"albumname":"专辑","cover":"https://test.invalid/c.jpg","songs":[
		 {"title":"歌曲","artist":"Hanser Singer"}, {"title":"另一首","artist":"Other","tag":"伴奏"}]}]
		"""#).first)
		let artistFilter = MusicBlockFilter(blockedArtists: ["singer"])
		XCTAssertTrue(album.isVisible(using: artistFilter))
		XCTAssertEqual(album.visibleSongs(using: artistFilter).map(\.title), ["另一首"])
		let both = MusicBlockFilter(blockedArtists: ["singer"], blockAccompaniment: true)
		XCTAssertFalse(album.isVisible(using: both))
		XCTAssertTrue(album.visibleSongs(using: both).isEmpty)
		XCTAssertEqual(album.visibleSongs(using: MusicBlockFilter()).count, 2)
	}

	func testEmptyAlbumStillOffersRelatedContentAndIdentityIsStable() throws {
		let json = #"[{"albumname":"专辑","cover":"https://test.invalid/c.jpg","staff":"名单","songs":null}]"#
		let first = try XCTUnwrap(try decode(json).first)
		let second = try XCTUnwrap(try decode(json).first)
		XCTAssertEqual(first.id, second.id)
		XCTAssertTrue(first.isVisible(using: MusicBlockFilter(blockedArtists: ["Hanser"], blockAccompaniment: true)))
		XCTAssertEqual(first.staff, "名单")
	}

	func testBadRootThrowsAndInvalidAlbumsAreSkipped() throws {
		XCTAssertThrowsError(try decode(#"{"error":"unavailable"}"#))
		XCTAssertEqual(try decode("[]"), [])
		XCTAssertTrue(try decode(#"[{"albumname":"","cover":"x"},{"albumname":"A"}]"#).isEmpty)
	}

	private func decode(_ json: String) throws -> [AlbumData] {
		try AlbumData.decodeFeed(from: Data(json.utf8))
	}
}

final class AudioDiscoveryTests: XCTestCase {
	func testSparseCatalogsMergeByDateAndKeepDistinctPlayableVersions() throws {
		let data = Data(#"""
		[{"index":"4","title":"常规","url":"https://test.invalid/one","date":"2026-11-28"},
		 {"title":"线下","down":"https://test.invalid/two","date":"2026/11/30","year":2026},
		 {"title":"重复","url":"https://test.invalid/two","date":"2026.11.29"},
		 {"title":"切片","url":"https://test.invalid/three","date":"11.29","year":"2026"}]
		"""#.utf8)
		let songs = try JSONDecoder().decode([MusicItem].self, from: data)
		XCTAssertEqual(songs[0].index, 4)
		XCTAssertEqual(songs[0].down, songs[0].url)
		XCTAssertEqual(RecentMusicSection.newest(songs).map(\.title), ["线下", "切片", "常规"])
	}

	@MainActor
	func testSpotlightUsesAdjacentLyricsAndFallsBackForCreditsOnly() {
		let lines = LRCParser.parse(content: "[00:01]母带后期处理工程师 Mastering Engineer: Studio\n[00:20]第一句\n[00:24]第二句\n[01:02]和声演唱：歌手")
		let excerpt = LyricSpotlight.pickExcerpt(from: lines)
		XCTAssertEqual(excerpt.map(\.text), ["第一句", "第二句"])
		XCTAssertEqual(excerpt.first?.timeInSeconds, 20)
		XCTAssertTrue(LyricSpotlight.pickExcerpt(from: [lines[0], lines[3]]).isEmpty)
	}

	func testHomeOrderRestoresMissingSectionsAndIgnoresObsoleteEntries() {
		let order = AudioHomeSection.ordered("library,obsolete,random,library")
		XCTAssertEqual(Array(order.prefix(2)), [.library, .random])
		XCTAssertEqual(Set(order), Set(AudioHomeSection.allCases))
		XCTAssertEqual(order.count, AudioHomeSection.allCases.count)
	}
}
