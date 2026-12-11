import Foundation

@MainActor
class XiamenViewModel: ObservableObject {
	@Published var dishes: [DishItem] = []; @Published var snacks: [SnackItem] = []
	@Published var categories: [String] = []; @Published var maoDishes: [DishItem] = []
	@Published var hanserPickLinks: [HanserPickItem] = []; @Published var marks: [XiamenMark] = []
	@Published var explorationPercent: Int = 0; @Published var isLoading = false; @Published var error: String?

	private let marksKey = "xiamen_marks"
	private var dishIndex: [String: DishItem] = [:]

	var checkedInMarks: [XiamenMark] { marks.filter(\.checkedIn).sorted { $0.updatedAt > $1.updatedAt } }
	var favoriteMarks: [XiamenMark] { marks.filter(\.favorite).sorted { $0.updatedAt > $1.updatedAt } }
	var hanserOriginalLink: String? { hanserPickLinks.first { $0.title.trimmingCharacters(in: .whitespaces) == "Hanser原文" }?.link }
	var hanserNavLinks: [HanserPickItem] { let orig = hanserOriginalLink; return hanserPickLinks.filter { $0.link != orig } }

	func loadAll(using api: APIClientProtocol) async {
		guard !isLoading else { return }
		isLoading = true; error = nil
		loadMarks(); updateExplorationPercent()
		async let dRes = try? api.fetchXiaMenDish()
		async let cRes = try? api.fetchXiamenCategories()
		async let sRes = try? api.fetchXiamenSnacks()
		async let mRes = try? api.fetchMaoRecommendation()
		async let hRes = try? api.fetchHanserPickLinks()
		let (d, c, s, m, h) = await (dRes, cRes, sRes, mRes, hRes)
		var failed: [String] = []
		if let d { dishes = d; updateExplorationPercent() } else { failed.append("憨推店铺") }
		if let c { categories = c } else { failed.append("店铺分类") }
		if let s { snacks = s } else { failed.append("小吃") }
		if let m { maoDishes = m } else { failed.append("毛推店铺") }
		rebuildDishIndex()
		if let h { hanserPickLinks = h } else { failed.append("导航链接") }
		if !failed.isEmpty { error = "加载失败：\(failed.joined(separator: "、"))。请重试。" }
		isLoading = false
	}

	func getDishesForCategory(_ category: String) -> [DishItem] { dishes.filter { $0.category == category }.openStoresFirst() }

	func dishByName(_ name: String) -> DishItem? {
		dishIndex[name] ?? dishIndex[DishItem.displayName(for: name)]
	}
	func toggleFavorite(_ dish: DishItem) { updateMark(for: dish) { $0.favorite.toggle() } }
	func toggleCheckIn(_ dish: DishItem) { updateMark(for: dish) { $0.checkedIn.toggle() } }
	func isFavorite(_ dish: DishItem) -> Bool { marks.first { $0.storeName == dish.dish_name }?.favorite ?? false }
	func isCheckedIn(_ dish: DishItem) -> Bool { marks.first { $0.storeName == dish.dish_name }?.checkedIn ?? false }

	private func rebuildDishIndex() {
		var index: [String: DishItem] = [:]
		for d in maoDishes { index[d.dish_name] = d; index[d.displayName] = d }
		for s in snacks {
			for d in s.mgShops { index[d.dish_name] = d; index[d.displayName] = d }
			for d in s.shops { index[d.dish_name] = d; index[d.displayName] = d }
		}
		for d in dishes { index[d.dish_name] = d; index[d.displayName] = d }
		dishIndex = index
	}

	private func updateMark(for dish: DishItem, mutate: (inout XiamenMark) -> Void) {
		var mark = marks.first { $0.storeName == dish.dish_name } ?? XiamenMark(storeName: dish.dish_name, address: dish.address)
		mutate(&mark); mark.updatedAt = Date()
		marks.removeAll { $0.storeName == dish.dish_name }
		if mark.favorite || mark.checkedIn { marks.append(mark) }
		if let data = try? JSONEncoder().encode(marks) { UserDefaults.standard.set(data, forKey: marksKey) }
		updateExplorationPercent()
	}

	private func updateExplorationPercent() {
		guard !dishes.isEmpty else { explorationPercent = 0; return }
		explorationPercent = min(100, Int(Double(marks.filter(\.checkedIn).count) / Double(dishes.count) * 100))
	}

	private func loadMarks() {
		guard let data = UserDefaults.standard.data(forKey: marksKey),
			  let loaded = try? JSONDecoder().decode([XiamenMark].self, from: data) else { return }
		marks = loaded
	}
}

struct XiamenMark: Codable, Identifiable {
	var id: String { storeName }
	let storeName: String; let address: String?
	var checkedIn, favorite: Bool; var updatedAt: Date
	init(storeName: String, address: String? = nil, checkedIn: Bool = false, favorite: Bool = false) {
		self.storeName = storeName; self.address = address; self.checkedIn = checkedIn; self.favorite = favorite; self.updatedAt = Date()
	}
}
