import XCTest
import Combine
@testable import MGAide

final class AudioBlockingTests: XCTestCase {
	func testArtistGroupsMergeCaseVariantsInOriginalOrder() {
		let names = ArtistGroup.names(in: " Hanser\t花たん\nHANSER　花たん Hanser ")
		let groups = ArtistGroup.groups(from: names)
		XCTAssertEqual(groups.map(\.id), ["hanser", "花たん"])
		XCTAssertEqual(groups.first?.variants, ["Hanser", "HANSER"])
		XCTAssertEqual(groups.first?.displayName, "Hanser、HANSER")
		XCTAssertTrue(ArtistGroup.groups(from: ["", "  "]).isEmpty)
	}

	func testArtistBlockingMatchesWholeCollaboratorNamesIgnoringCase() {
		let filter = MusicBlockFilter(blockedArtists: [" Singer ", "花たん"])
		XCTAssertTrue(filter.excludes(title: "合唱", artist: "hanser\tSINGER"))
		XCTAssertTrue(filter.excludes(title: "合唱", artist: "Hanser　花たん"))
		XCTAssertFalse(filter.excludes(title: "Singer", artist: "Singer2"))
		XCTAssertFalse(filter.excludes(title: "花たん", artist: ""))
	}

	func testAccompanimentUsesTitleOrTagButNotArtistAndDefaultsOff() {
		let filter = MusicBlockFilter(blockAccompaniment: true)
		XCTAssertTrue(filter.excludes(title: "歌曲（伴奏）", artist: "Hanser"))
		XCTAssertTrue(filter.excludes(title: "歌曲", artist: "Hanser", tag: "翻唱 伴奏"))
		XCTAssertFalse(filter.excludes(title: "歌曲", artist: "伴奏乐队"))
		XCTAssertFalse(filter.excludes(title: "Instrumental", artist: "Hanser"))
		XCTAssertFalse(MusicBlockFilter().excludes(title: "歌曲伴奏", artist: "Singer", tag: "伴奏"))
	}

	func testArtistAndAccompanimentRulesAreIndependent() {
		let filter = MusicBlockFilter(blockedArtists: ["Singer"], blockAccompaniment: true)
		XCTAssertTrue(filter.excludes(title: "歌曲", artist: "Singer"))
		XCTAssertTrue(filter.excludes(title: "歌曲伴奏", artist: "Another"))
		XCTAssertFalse(filter.excludes(title: "歌曲", artist: "Another"))
	}

	@MainActor
	func testSettingsPersistAndUnblockAllCaseVariantsWithoutRemovingOtherRules() async {
		let suite = "AudioBlockingTests.\(UUID())"
		let defaults = UserDefaults(suiteName: suite)!
		defer { defaults.removePersistentDomain(forName: suite) }
		let settings = AudioBlockSettings(defaults: defaults)
		let singer = ArtistGroup.groups(from: ["Singer", "SINGER"])[0]
		let other = ArtistGroup.groups(from: ["Other"])[0]
		XCTAssertTrue(settings.block(singer))
		settings.block(singer)
		settings.block(other)
		settings.setBlockAccompaniment(true)
		let restored = AudioBlockSettings(defaults: defaults)
		XCTAssertEqual(restored.filter.blockedArtists, ["Singer", "SINGER", "Other"])
		XCTAssertTrue(restored.filter.blockAccompaniment)
		restored.unblock(ArtistGroup.groups(from: ["singer"])[0])
		XCTAssertEqual(restored.filter.blockedArtists, ["Other"])
		XCTAssertTrue(restored.filter.blockAccompaniment)
		XCTAssertEqual(AudioBlockSettings(defaults: defaults).filter, restored.filter)
	}

	@MainActor
	func testHanserEasterEggRejectsBlockingAndCanClearLegacyVariants() async {
		let suite = "AudioBlockingTests.\(UUID())"
		let defaults = UserDefaults(suiteName: suite)!
		defer { defaults.removePersistentDomain(forName: suite) }
		let settings = AudioBlockSettings(defaults: defaults)
		for name in ["Hanser", "HANSER", "hanser_Official"] {
			let group = ArtistGroup.groups(from: [name])[0]
			XCTAssertTrue(group.triggersHanserEasterEgg)
			XCTAssertFalse(settings.block(group))
		}
		XCTAssertTrue(AudioBlockSettings(defaults: defaults).filter.blockedArtists.isEmpty)
		defaults.set(["Hanser", "HANSER", "Other"], forKey: "mgaide.blockedArtists")
		let legacy = AudioBlockSettings(defaults: defaults)
		legacy.unblock(ArtistGroup.groups(from: ["hanser"])[0])
		XCTAssertEqual(legacy.filter.blockedArtists, ["Other"])
	}

	@MainActor
	func testObserversReceiveNewFilterImmediatelyAndSkipNoOpChanges() async {
		let suite = "AudioBlockingTests.\(UUID())"
		let defaults = UserDefaults(suiteName: suite)!
		defer { defaults.removePersistentDomain(forName: suite) }
		let settings = AudioBlockSettings(defaults: defaults)
		var snapshots: [MusicBlockFilter] = []
		let subscription = settings.$filter.sink { snapshots.append($0) }
		settings.setBlockAccompaniment(true)
		settings.setBlockAccompaniment(true)
		settings.setBlockAccompaniment(false)
		XCTAssertEqual(snapshots.map(\.blockAccompaniment), [false, true, false])
		withExtendedLifetime(subscription) {}
	}
}
