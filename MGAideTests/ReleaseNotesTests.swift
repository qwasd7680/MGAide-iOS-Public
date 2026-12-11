import XCTest
@testable import MGAide

final class ReleaseNotesTests: XCTestCase {
	func testInlineMarkdownRemovesDelimitersAndPreservesEmphasisLinksAndCode() throws {
		let blocks = ReleaseNotesBlock.parse("支持 **粗体**、[发布页面](https://example.com/releases) 和 `8.5.001`。")
		let block = try XCTUnwrap(blocks.first)
		XCTAssertEqual(blocks.count, 1)
		XCTAssertEqual(String(block.text.characters), "支持 粗体、发布页面 和 8.5.001。")
		XCTAssertTrue(block.text.runs.contains { run in
			run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
				&& String(block.text[run.range].characters) == "粗体"
		})
		XCTAssertTrue(block.text.runs.contains { $0.link?.absoluteString == "https://example.com/releases" })
		XCTAssertTrue(block.text.runs.contains { $0.inlinePresentationIntent?.contains(.code) == true })
	}

	func testHeadingsParagraphsAndNestedListsHaveSeparateLayoutBlocks() {
		let blocks = ReleaseNotesBlock.parse("""
		## 更新说明
		第一行
		第二行

		- 第一项
		  - 子项
		- 第二项

		1. 安装
		2. 打开
		""")
		XCTAssertEqual(blocks.map { String($0.text.characters) }, ["更新说明", "第一行\n第二行", "第一项", "子项", "第二项", "安装", "打开"])
		XCTAssertEqual(blocks.map(\.headingLevel), [2, nil, nil, nil, nil, nil, nil])
		XCTAssertEqual(blocks.map(\.listDepth), [0, 0, 1, 2, 1, 1, 1])
		XCTAssertEqual(blocks.map(\.marker), [nil, nil, "•", "•", "•", "1.", "2."])
	}

	func testListContinuationKeepsIndentationWithoutRepeatingMarker() {
		let blocks = ReleaseNotesBlock.parse("""
		- 第一段

		  第二段
		""")
		XCTAssertEqual(blocks.map { String($0.text.characters) }, ["第一段", "第二段"])
		XCTAssertEqual(blocks.map(\.listDepth), [1, 1])
		XCTAssertEqual(blocks.map(\.marker), ["•", nil])
		XCTAssertTrue(ReleaseNotesBlock.parse("").isEmpty)
	}
}

final class BetaReleaseNoticeTests: XCTestCase {
	func testAcknowledgementIsStoredForThisBetaAcrossLaunches() throws {
		let suite = "BetaReleaseNoticeTests." + UUID().uuidString
		defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
		let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
		let beta = AppBuildRelease(version: "8.6.0", channel: "beta")
		XCTAssertEqual(beta.displayVersion, "8.6.0-beta")
		XCTAssertTrue(beta.needsNotice(in: defaults))
		beta.acknowledge(in: defaults)
		let nextLaunch = try XCTUnwrap(UserDefaults(suiteName: suite))
		XCTAssertFalse(beta.needsNotice(in: nextLaunch))
		XCTAssertTrue(AppBuildRelease(version: "8.6.1", channel: "beta").needsNotice(in: nextLaunch))
	}

	func testStableAndUnconfiguredBuildsHaveNoBetaNoticeOrSuffix() {
		for channel in [nil, "", "stable", "$(MGAIDE_RELEASE_CHANNEL)"] as [String?] {
			let release = AppBuildRelease(version: "8.6.0", channel: channel)
			XCTAssertEqual(release.displayVersion, "8.6.0")
			XCTAssertFalse(release.needsNotice())
		}
	}
}
