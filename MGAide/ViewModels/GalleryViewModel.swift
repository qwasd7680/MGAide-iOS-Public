import Foundation

enum GalleryCategory: String, CaseIterable, Identifiable {
	case home = "主页", uncategorized = "默认", portrait = "竖屏精选", landscape = "横屏精选"
	case watch = "手表精选", live = "动态壁纸", comic = "漫画", emoji = "表情包"
	var id: String { rawValue }
}

struct GallerySection: Identifiable, Hashable {
	let title: String; let items: [WallpaperItem]; let totalCount: Int
	var id: String { title }
	var previewItems: [WallpaperItem] { Array(items.prefix(5)) }
}

@MainActor
class GalleryViewModel: ObservableObject {
	private static var cachedItems: [WallpaperItem] = []
	@Published var items: [WallpaperItem] = []; @Published var isLoading = false
	@Published var error: String?; @Published var selectedCategory: GalleryCategory = .home
	private var hasLoaded = false

	func load(using client: APIClientProtocol) async {
		guard !hasLoaded, !isLoading else { return }
		if !Self.cachedItems.isEmpty { items = Self.cachedItems }
		isLoading = true; error = nil
		defer { isLoading = false }
		do {
			let fetched = try await client.fetchGalleryItems().sorted { $0.date > $1.date }
			try Task.checkCancellation()
			items = fetched; Self.cachedItems = fetched; hasLoaded = true
		} catch {
			guard !Task.isCancelled else { return }
			if items.isEmpty { self.error = error.localizedDescription }
			print("[Gallery] Load error: \(error)")
		}
	}

	var filteredItems: [WallpaperItem] {
		switch selectedCategory {
		case .home: items
		case .portrait: items.filter { $0.isPortrait && !$0.isLive }
		case .landscape: items.filter { $0.isLandscape && !$0.isLive }
		case .watch: items.filter(\.isWatch)
		case .live: items.filter(\.isLive)
		case .comic: items.filter(\.isComic)
		case .emoji: items.filter(\.isEmoji)
		case .uncategorized: items.filter { !$0.isLive && !$0.isComic && !$0.isEmoji }
		}
	}

	var sections: [GallerySection] {
		guard selectedCategory == .home else { return [] }
		let recent = Array(items.prefix(15))
		let grouped = Dictionary(grouping: items.filter { !$0.type.isEmpty }, by: \.type)
			.sorted { ($0.value.map(\.date).max() ?? "") > ($1.value.map(\.date).max() ?? "") }
		return [GallerySection(title: "近期上新", items: recent, totalCount: recent.count)]
			+ grouped.map { GallerySection(title: $0.key, items: $0.value, totalCount: $0.value.count) }
	}
}
