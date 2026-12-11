import Combine
import Foundation

struct ArtistGroup: Identifiable, Equatable {
	let id: String; var variants: [String]
	var displayName: String { variants.joined(separator: "、") }
	var triggersHanserEasterEgg: Bool { id.contains("hanser") }
	static func key(for name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
	static func names(in artist: String) -> [String] { artist.split(whereSeparator: \.isWhitespace).map(String.init) }
	static func groups(from names: [String]) -> [ArtistGroup] {
		var groups: [ArtistGroup] = [], indices: [String: Int] = [:]
		for name in names {
			let key = key(for: name); guard !key.isEmpty else { continue }
			if let i = indices[key] { if !groups[i].variants.contains(name) { groups[i].variants.append(name) } }
			else { indices[key] = groups.count; groups.append(ArtistGroup(id: key, variants: [name])) }
		}
		return groups
	}
}

struct MusicBlockFilter: Equatable {
	let blockedArtists: [String]; let blockAccompaniment: Bool; private let blockedKeys: Set<String>
	init(blockedArtists: [String] = [], blockAccompaniment: Bool = false) {
		self.blockedArtists = blockedArtists; self.blockAccompaniment = blockAccompaniment
		self.blockedKeys = Set(blockedArtists.map(ArtistGroup.key))
	}
	func excludes(title: String, artist: String, tag: String? = nil) -> Bool {
		if blockAccompaniment && (title.contains("伴奏") || tag?.contains("伴奏") == true) { return true }
		guard !blockedKeys.isEmpty else { return false }
		return blockedKeys.contains(ArtistGroup.key(for: artist))
			|| ArtistGroup.names(in: artist).contains { blockedKeys.contains(ArtistGroup.key(for: $0)) }
	}
}

@MainActor
final class AudioBlockSettings: ObservableObject {
	@Published private(set) var filter: MusicBlockFilter
	private let defaults: UserDefaults
	private static let artistsKey = "mgaide.blockedArtists", accompanimentKey = "mgaide.blockAccompaniment"
	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		filter = MusicBlockFilter(blockedArtists: defaults.stringArray(forKey: Self.artistsKey) ?? [], blockAccompaniment: defaults.bool(forKey: Self.accompanimentKey))
	}
	var summary: String {
		let groups = ArtistGroup.groups(from: filter.blockedArtists)
		return groups.isEmpty ? "未屏蔽" : groups.prefix(3).map(\.displayName).joined(separator: "、") + (groups.count > 3 ? "…" : "")
	}
	@discardableResult func block(_ group: ArtistGroup) -> Bool {
		guard !group.triggersHanserEasterEgg else { return false }
		update(artists: ArtistGroup.groups(from: filter.blockedArtists + group.variants).flatMap(\.variants), accompaniment: filter.blockAccompaniment); return true
	}
	func unblock(_ group: ArtistGroup) { update(artists: filter.blockedArtists.filter { ArtistGroup.key(for: $0) != group.id }, accompaniment: filter.blockAccompaniment) }
	func setBlockAccompaniment(_ enabled: Bool) { update(artists: filter.blockedArtists, accompaniment: enabled) }
	private func update(artists: [String], accompaniment: Bool) {
		let next = MusicBlockFilter(blockedArtists: artists, blockAccompaniment: accompaniment); guard next != filter else { return }
		defaults.set(artists, forKey: Self.artistsKey); defaults.set(accompaniment, forKey: Self.accompanimentKey); filter = next
	}
}
