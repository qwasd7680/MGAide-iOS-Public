import XCTest
@testable import MGAide

final class HanserDynamicTests: XCTestCase {
	func testClubPostUsesNumericIdentityShanghaiTimeAndOriginalImages() throws {
		let data = Data(#"""
		{"code":0,"list":[
		 {"id":"123","title":" 原帖 ","content":"正文","author":{"nickname":"hanserLIVE"},
		  "post_time":"2026-11-27 22:24:50","likes":"4","replies":2,
		  "primaryPictures":["//cdn.2550505.com/original.png", "https://cdn.2550505.com/original.png"],
		  "pictures":["https://cdn.2550505.com/thumbnail.png"]},
		 {"id":123,"title":"重复"},null,{"id":"../not-a-post"},
		 {"id":124,"primaryPictures":["file:///private/item"],"pictures":["https://cdn.2550505.com/fallback.jpg"]}]}
		"""#.utf8)
		let posts = try HanserDynamicService.decode(data, from: .club)
		XCTAssertEqual(posts.map(\.id), ["club.123", "club.124"])
		XCTAssertEqual(posts[0].date, ISO8601DateFormatter().date(from: "2026-11-27T14:24:50Z"))
		XCTAssertEqual(posts[0].originalURL.absoluteString, "https://2550505.com/post/123")
		XCTAssertEqual(posts[0].title, "原帖")
		XCTAssertEqual(posts[0].likes, 4)
		XCTAssertEqual(posts[0].replies, 2)
		XCTAssertEqual(posts[0].images.map(\.absoluteString), ["https://cdn.2550505.com/original.png"])
		XCTAssertEqual(posts[1].images.map(\.absoluteString), ["https://cdn.2550505.com/fallback.jpg"])
	}

	func testBiliOpusAndForwardPreserveTextImagesAndOriginalPost() throws {
		let data = Data(#"""
		{"code":0,"data":{"items":[
		 {"id_str":"1000000000000000001","modules":{"module_author":{"name":"Hanser","pub_ts":1000},
		   "module_dynamic":{"major":{"opus":{"title":"标题","summary":{"text":"图文正文"},"pics":[{"url":"http://i0.hdslb.com/a.jpg"}]}}},
		   "module_stat":{"like":{"count":3}}}},
		 {"id":8,"modules":{"module_dynamic":{"desc":{"text":"转发正文"}}},
		  "orig":{"modules":{"module_dynamic":{"major":{"archive":{"title":"原视频","desc":"视频介绍","cover":"https://i0.hdslb.com/v.jpg"}}}}}}]}}
		"""#.utf8)
		let posts = try HanserDynamicService.decode(data, from: .bilibili)
		XCTAssertEqual(posts.count, 2)
		XCTAssertEqual(posts[0].title, "标题")
		XCTAssertEqual(posts[0].body, "图文正文")
		XCTAssertEqual(posts[0].date?.timeIntervalSince1970, 1000)
		XCTAssertEqual(posts[0].originalURL.absoluteString, "https://t.bilibili.com/1000000000000000001")
		XCTAssertEqual(posts[0].images.first?.scheme, "https")
		XCTAssertNil(posts[0].replies)
		XCTAssertEqual(posts[1].quotedBody, "原视频\n视频介绍")
		XCTAssertEqual(posts[1].images.first?.lastPathComponent, "v.jpg")
	}

	func testEmptyPageIsDifferentFromARejectedOrMalformedResponse() throws {
		XCTAssertTrue(try HanserDynamicService.decode(Data(#"{"code":0,"list":[]}"#.utf8), from: .club).isEmpty)
		XCTAssertThrowsError(try HanserDynamicService.decode(Data(#"{"code":-412}"#.utf8), from: .bilibili))
		XCTAssertThrowsError(try HanserDynamicService.decode(Data(#"{"code":0,"data":{}}"#.utf8), from: .bilibili))
	}

	@MainActor
	func testPartialRefreshKeepsPreviouslyVisiblePostsAndLaterRecovers() async throws {
		let service = FeedFixture()
		let model = HanserDynamicViewModel(service: service)
		await service.set(.club, result: .success([post(.club, "1", time: 200)]))
		await service.set(.bilibili, result: .success([post(.bilibili, "1", time: 100)]))
		await model.refresh()
		XCTAssertEqual(model.posts.map(\.id), ["club.1", "bilibili.1"])

		await service.set(.club, result: .success([post(.club, "2", time: 300)]))
		await service.set(.bilibili, result: .failure(.init(.notConnectedToInternet)))
		await model.refresh()
		XCTAssertEqual(model.posts.map(\.id), ["club.2", "bilibili.1"])
		XCTAssertEqual(model.failedSources, [.bilibili])

		await service.set(.bilibili, result: .success([]))
		await model.refresh()
		XCTAssertTrue(model.failedSources.isEmpty)
		XCTAssertEqual(model.posts.map(\.id), ["club.2"])
	}

	private func post(_ source: HanserDynamicSource, _ id: String, time: Double) -> HanserDynamicPost {
		HanserDynamicPost(source: source, postID: id, title: "动态", body: "", quotedBody: "",
			author: "Hanser", avatar: nil, date: Date(timeIntervalSince1970: time), images: [], likes: nil, replies: nil)
	}
}

private actor FeedFixture: HanserDynamicServiceProtocol {
	private var results: [HanserDynamicSource: Result<[HanserDynamicPost], URLError>] = [:]
	func set(_ source: HanserDynamicSource, result: Result<[HanserDynamicPost], URLError>) {
		results[source] = result
	}
	func posts(from source: HanserDynamicSource) async throws -> [HanserDynamicPost] {
		try results[source, default: .success([])].get()
	}
}
