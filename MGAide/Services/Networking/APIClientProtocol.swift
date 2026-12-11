import Foundation
import SwiftData

protocol APIClientProtocol {
	func fetchMusicList() async throws -> [MusicItem]
	func fetchAlbums() async throws -> [AlbumData]
	func fetchXiaMenDish() async throws -> [DishItem]
	func fetchXiamenSnacks() async throws -> [SnackItem]
	func fetchXiamenCategories() async throws -> [String]
	func fetchMaoRecommendation() async throws -> [DishItem]
	func fetchSliceList() async throws -> [MusicItem]
	func fetchLiveList() async throws -> [MusicItem]
	func fetchGalleryItems() async throws -> [WallpaperItem]
	func fetchMarketResources() async throws -> [MarketResourceItem]
	func fetchEvents() async throws -> [EventData]
	func fetchQqGroups() async throws -> [QqGroupItem]
	func fetchHanserPickLinks() async throws -> [HanserPickItem]
	func fetchArticleRecommendations() async throws -> [ArticleItem]
	func getUserInfo() async throws -> UserInfo
	func login(account: String, password: String) async throws
	func logout() async throws
	@MainActor
	func logoutAndClearUserCache(in context: ModelContext) async throws
	@MainActor
	func getAndPersistUserInfo(in context: ModelContext) async throws -> UserInfo
	@MainActor
	func loginAndPersistUserInfo(account: String, password: String, in context: ModelContext) async throws -> UserInfo
}
