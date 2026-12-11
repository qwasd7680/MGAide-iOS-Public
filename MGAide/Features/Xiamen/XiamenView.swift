import SwiftUI
import SDWebImageSwiftUI

struct XiamenView: View {
	@EnvironmentObject private var appModel: AppModel; @StateObject private var viewModel = XiamenViewModel()
	@State private var selectedTab = 0; @State private var selectedDish: DishItem?; @State private var selectedSnack: SnackItem?
	private let tabs = ["主页", "憨推", "毛推", "鼓浪屿", "圣地巡游"]
	var body: some View {
		VStack(spacing: 0) {
			Picker("", selection: $selectedTab) { ForEach(tabs.indices, id: \.self) { Text(tabs[$0]).tag($0) } }.pickerStyle(.segmented).padding(.horizontal, 16).padding(.vertical, 8)
			if viewModel.isLoading { ProgressView("正在加载厦门内容…").frame(maxWidth: .infinity).padding(.vertical, 8) }
			else if let error = viewModel.error { HStack(spacing: 8) { Text(error).font(.caption).foregroundColor(.secondary); Spacer(minLength: 0); Button("重试") { Task { await viewModel.loadAll(using: appModel.apiClient) } } }.padding(.horizontal, 16).padding(.vertical, 8) }
			TabView(selection: $selectedTab) {
				XiamenHomeTabContent(viewModel: viewModel, onSelectDish: { selectedDish = $0 }).tag(0)
				XiamenDepartureTabContent(viewModel: viewModel, onSelectDish: { selectedDish = $0 }, onSelectSnack: { selectedSnack = $0 }).tag(1)
				xiamenScroll(spacing: 24) { CategorizedDishSections(dishes: viewModel.maoDishes, orderedCategories: nil) { selectedDish = $0 } }.tag(2)
				GulangyuTabContent().tag(3); SacredSiteTabContent().tag(4)
			}.tabViewStyle(.page(indexDisplayMode: .never))
		}
		.themedPageBackground().readableContent().navigationTitle("厦门").navigationBarTitleDisplayMode(.inline)
		.sheet(item: $selectedDish) { StoreDetailSheet(dish: $0, viewModel: viewModel) { selectedDish = $0 } }
		.sheet(item: $selectedSnack) { SnackDetailSheet(snack: $0, viewModel: viewModel) }
		.task { if viewModel.dishes.isEmpty { await viewModel.loadAll(using: appModel.apiClient) } }
	}
}
struct XiamenHomeTabContent: View {
	@ObservedObject var viewModel: XiamenViewModel; let onSelectDish: (DishItem) -> Void; @State private var marksTab = 0
	var body: some View {
		xiamenScroll(spacing: 16) {
			ZStack(alignment: .topLeading) {
				LinearGradient(colors: [.blue.opacity(0.6), .indigo.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing)
				Text("厦门探索度").font(.subheadline.weight(.medium)).foregroundColor(.white.opacity(0.9)).padding([.top, .leading], 20)
				Text("\(viewModel.explorationPercent)%").font(.system(size: 64, weight: .bold, design: .rounded)).foregroundColor(.white).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(.leading, 16).padding(.bottom, 10)
				Image(systemName: "location.circle.fill").font(.system(size: 34)).foregroundColor(.white.opacity(0.85)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(16)
			}.frame(height: 200).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous)).padding(.horizontal, 16).padding(.top, 8)
			VStack(spacing: 0) {
				Picker("足迹", selection: $marksTab) { Text("打卡 (\(viewModel.checkedInMarks.count))").tag(0); Text("收藏 (\(viewModel.favoriteMarks.count))").tag(1) }.pickerStyle(.segmented).padding(.horizontal, 16).padding(.vertical, 10)
				let marks = marksTab == 0 ? viewModel.checkedInMarks : viewModel.favoriteMarks
				if marks.isEmpty {
					VStack(spacing: 8) { Image(systemName: marksTab == 0 ? "checkmark.circle" : "heart").font(.system(size: 32)).foregroundColor(.secondary); Text(marksTab == 0 ? "暂无打卡" : "暂无收藏").font(.subheadline).foregroundColor(.secondary) }.frame(maxWidth: .infinity).padding(.vertical, 40)
				} else {
					LazyVStack(spacing: 8) {
						ForEach(marks) { mark in
							Button { if let dish = viewModel.dishByName(mark.storeName) { onSelectDish(dish) } } label: {
								HStack(spacing: 12) {
									remoteFillImage(viewModel.dishByName(mark.storeName)?.image, fallbackIcon: nil).frame(width: 50, height: 50).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
									VStack(alignment: .leading, spacing: 3) { Text(mark.storeName).font(.subheadline.weight(.semibold)).foregroundColor(.primary).lineLimit(1).marquee(); if let addr = mark.address, !addr.isEmpty { Text(addr).font(.caption).foregroundColor(.secondary).lineLimit(1).marquee() } }
									Spacer(); Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundColor(.secondary)
								}.padding(.horizontal, 16).padding(.vertical, 10)
							}.buttonStyle(.plain)
						}
					}.padding(.bottom, 10)
				}
			}.xiamenCard(24).padding(.horizontal, 16)
		}
	}
}
struct XiamenDepartureTabContent: View {
	@ObservedObject var viewModel: XiamenViewModel; let onSelectDish: (DishItem) -> Void; let onSelectSnack: (SnackItem) -> Void; @State private var showNavSheet = false
	var body: some View {
		xiamenScroll(spacing: 24) {
			if !viewModel.snacks.isEmpty { ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 12) { ForEach(viewModel.snacks) { s in SnackCardView(snack: s).onTapGesture { onSelectSnack(s) } } }.padding(.horizontal, 16) } }
			let normalized = viewModel.categories.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
			CategorizedDishSections(dishes: viewModel.dishes, orderedCategories: Array(normalized.dropFirst()), onSelect: onSelectDish)
			HStack(spacing: 12) {
				bottomButton("查看原文", icon: "arrow.up.right.square", disabled: viewModel.hanserOriginalLink == nil) { openExternalURL(viewModel.hanserOriginalLink) }
				bottomButton("导航上查看", icon: "location.fill", disabled: viewModel.hanserNavLinks.isEmpty) { showNavSheet = true }
			}.padding(.horizontal, 16).padding(.top, 4)
		}.sheet(isPresented: $showNavSheet) {
			modalListSheet(title: "在导航上查看", detents: [.medium, .large], dismiss: { showNavSheet = false }) {
				List(viewModel.hanserNavLinks) { item in Button { if openExternalURL(item.link) { showNavSheet = false } } label: { VStack(alignment: .leading, spacing: 4) { Text(item.title).font(.headline); if !item.id.isEmpty { Text(item.id).font(.caption).foregroundColor(.secondary) } } } }
			}
		}
	}
	private func bottomButton(_ title: LocalizedStringKey, icon: String, disabled: Bool, action: @escaping () -> Void) -> some View {
		Button(action: action) { Label(title, systemImage: icon).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 14).xiamenCard(14) }.buttonStyle(.plain).disabled(disabled)
	}
}
struct GulangyuTabContent: View {
	@State private var showMapViewer = false
	private let mapImagePath = "2026/01/26/AxTBmREm_image_%E6%89%8B%E7%BB%98%E4%BA%86%E4%B8%80%E4%BB%BD%E4%BC%9A%E5%91%BC%E5%90%B8%E7%9A%84%E9%BC%93%E6%B5%AA%E5%B1%BF%E6%BC%AB%E6%AD%A5%E5%9C%B0%E5%9B%BE..._0.png"
	var body: some View {
		let mapURL = ContentEndpoints.current?.url(forPath: mapImagePath)
		xiamenScroll(alignment: .leading, spacing: 16) {
			guideHeader("鼓浪屿攻略", subtitle: "享受沙滩、俯瞰厦门、走走博物馆，感受独特的厦门温柔")
			Button { showMapViewer = true } label: { HStack { Text("🗺️ 查看地图").font(.headline); Spacer(); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundColor(.secondary) }.padding(16).xiamenCard(20) }.buttonStyle(.plain).padding(.horizontal, 16).disabled(mapURL == nil)
			ForEach(gulangyuSections) { section in
				VStack(alignment: .leading, spacing: 8) {
					Text(section.name).font(.headline)
					ForEach(section.content.components(separatedBy: "\n").filter { !$0.isEmpty }, id: \.self) { line in HStack(alignment: .top, spacing: 8) { Circle().fill(Color.primary.opacity(0.6)).frame(width: 5, height: 5).padding(.top, 7); Text(line).font(.subheadline).foregroundColor(.secondary) } }
				}.padding(16).frame(maxWidth: .infinity, alignment: .leading).xiamenCard(20).padding(.horizontal, 16)
			}
		}.sheet(isPresented: $showMapViewer) { if let mapURL { AppImageViewer(title: "鼓浪屿地图", imageURLs: [mapURL.absoluteString]) } }
	}
}
struct SacredSiteTabContent: View {
	@State private var selectedMode = 0
	private static let cachedRegionItems: [SacredSiteItem] = decodeGzipBase64(sacredSiteRegionLuaGzipBase64).map(parseSacredSiteItems(from:)) ?? []
	var body: some View {
		xiamenScroll(alignment: .leading, spacing: 16) {
			guideHeader("圣地巡游", subtitle: "走遍《一道厦门》，跟随憨的脚印欣赏独特的美")
			Picker("查看模式", selection: $selectedMode) { Text("按时长查看").tag(0); Text("按区域查看").tag(1); Text("在地图查看").tag(2) }.pickerStyle(.segmented).padding(.horizontal, 16)
			if selectedMode == 0 {
				VStack(spacing: 12) { ForEach(sacredSpots) { spotCard($0) } }.padding(.horizontal, 16)
			} else if selectedMode == 1 {
				LazyVStack(alignment: .leading, spacing: 12) {
					ForEach(Array(Self.cachedRegionItems.enumerated()), id: \.offset) { _, item in
						switch item {
						case .text(let text, let size): Text(text).font(size >= 20 ? .headline : .subheadline).foregroundColor(size >= 20 ? .primary : .secondary).padding(.horizontal, 16)
						case .imageRow(let paths):
							if let endpoints = ContentEndpoints.current {
								ScrollView(.horizontal, showsIndicators: false) {
									HStack(spacing: 8) {
										ForEach(Array(paths.enumerated()), id: \.offset) { _, path in
											WebImage(url: endpoints.url(forPath: path)).resizable().indicator(.activity).scaledToFill()
												.frame(width: 260, height: 160).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
										}
									}
								}.padding(.horizontal, 16)
							}
						}
					}
				}
			} else {
				VStack(spacing: 12) {
					if let url = ContentEndpoints.current?.url(forPath: sacredSiteMapImagePath) { WebImage(url: url).resizable().indicator(.activity).scaledToFit().frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)) }
					mapLinkButton("打开高德地图收藏夹", icon: "map.fill", urlString: sacredSiteMapFolderURI, prominent: true)
					mapLinkButton("查看原帖", icon: "safari", urlString: sacredSiteOriginalPostURL, prominent: false)
				}.padding(.horizontal, 16)
			}
		}
	}
	private func spotCard(_ spot: SacredSpot) -> some View {
		ZStack(alignment: .bottomLeading) {
			remoteFillImage(ContentEndpoints.current?.url(forPath: spot.imagePath).absoluteString, fallbackIcon: nil).frame(maxWidth: .infinity).frame(height: 200)
			LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
			HStack {
				VStack(alignment: .leading, spacing: 2) { Text(spot.timestamp).font(.headline).foregroundColor(.white); Text(spot.author).font(.caption).foregroundColor(.white.opacity(0.8)) }
				Spacer(); Button { openExternalURL(spot.navUri) } label: { Image(systemName: "arrow.triangle.turn.up.right.circle.fill").font(.system(size: 28)).foregroundColor(.white) }
			}.padding(12)
		}.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
	}
	private func mapLinkButton(_ title: LocalizedStringKey, icon: String, urlString: String, prominent: Bool) -> some View {
		Button { openExternalURL(urlString) } label: { Label(title, systemImage: icon).font(.subheadline.weight(.medium)).frame(maxWidth: .infinity).padding(.vertical, 14).background(prominent ? Color.accentColor : Color(.secondarySystemGroupedBackground)).foregroundColor(prominent ? .white : .primary).clipShape(RoundedRectangle(cornerRadius: 12)) }
	}
}
struct StoreDetailSheet: View {
	let dish: DishItem; @ObservedObject var viewModel: XiamenViewModel; let onSelectDish: (DishItem) -> Void
	@Environment(\.dismiss) private var dismiss
	@State private var showFullMenu = false; @State private var selectedImage: ImageSelection?; @State private var showPhoneSheet = false; @State private var showNavSheet = false
	private struct ImageSelection: Identifiable { let id = UUID(); let urls: [String]; let index: Int }
	private var availableNavigation: NavLink? { dish.nav.first { !$0.amap.isEmpty || !$0.baidu.isEmpty } }
	var body: some View {
		let isFav = viewModel.isFavorite(dish), isChecked = viewModel.isCheckedIn(dish)
		detailSheetShell(heroURL: dish.images.first(where: { !$0.isEmpty }) ?? (!dish.image.isEmpty ? dish.image : nil), fallbackIcon: "photo", onTapHero: { selectedImage = ImageSelection(urls: dish.images.isEmpty ? [dish.image] : dish.images, index: 0) }, dismiss: dismiss) {
			VStack(alignment: .leading, spacing: 8) {
				Text(dish.displayName).font(.title2.bold())
				if let status = dish.closureStatus { Label(status.rawValue, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary) }
				if !dish.address.isEmpty { Text(dish.address).font(.subheadline).foregroundColor(.secondary) }
				if !dish.phones.isEmpty { Button { showPhoneSheet = true } label: { Label("联系电话", systemImage: "phone.fill").font(.subheadline) } }
				VStack(alignment: .leading, spacing: 6) {
					if dish.star_rating > 0 { HStack(spacing: 2) { ForEach(0..<5, id: \.self) { Image(systemName: $0 < dish.star_rating ? "star.fill" : "star").font(.caption).foregroundColor(.yellow) } } }
					if !dish.business_hours.isEmpty { Text(dish.business_hours).font(.caption).foregroundColor(.secondary) }
				}
			}
			if !dish.prices.isEmpty {
				VStack(alignment: .leading, spacing: 12) {
					HStack { Text("菜单").font(.headline); Spacer(); Button("查看全部") { showFullMenu = true }.font(.subheadline) }
					LazyVGrid(columns: twoColumns(8, minimum: 0), spacing: 8) {
						ForEach(Array(dish.prices.prefix(6).enumerated()), id: \.offset) { _, item in
							VStack(alignment: .leading, spacing: 4) { Text(item.name).font(.subheadline).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading); Text(item.price).font(.subheadline.weight(.medium)).foregroundColor(.accentColor).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading) }.padding(.vertical, 6).padding(.horizontal, 10).background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
						}
					}
				}
			}
			if dish.images.count > 1 {
				VStack(alignment: .leading, spacing: 12) {
					HStack { Text("照片").font(.headline); Text("共 \(dish.images.count) 张").font(.caption).foregroundStyle(.secondary); Spacer(); Button("查看全部") { selectedImage = ImageSelection(urls: dish.images, index: 0) }.font(.subheadline) }
					ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { ForEach(Array(dish.images.prefix(5).enumerated()), id: \.offset) { i, img in if !img.isEmpty, let url = URL(string: img) { Button { selectedImage = ImageSelection(urls: dish.images, index: i) } label: { WebImage(url: url).resizable().indicator(.activity).scaledToFill().frame(width: 100, height: 100).clipShape(RoundedRectangle(cornerRadius: 8)) }.buttonStyle(.plain) } } } }
				}
			}
			if let intro = dish.intro, !intro.isEmpty { Text(intro).font(.subheadline).foregroundColor(.secondary) }
			if !dish.reviews.isEmpty { reviewList(title: "用户评价", reviews: dish.reviews) }
			if let nearby = dish.nearbyShops, !nearby.isEmpty {
				VStack(alignment: .leading, spacing: 8) {
					Text("附近店铺").font(.headline)
					LazyVGrid(columns: twoColumns(8, minimum: 0), spacing: 8) {
						ForEach(nearby, id: \.self) { name in
							let found = viewModel.dishByName(name), row = VStack(alignment: .leading, spacing: 2) { Text(DishItem.displayName(for: name)).font(.subheadline).foregroundColor(found != nil ? .primary : .secondary); if found == nil { Text("暂无详情").font(.caption2).foregroundColor(.secondary) } }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10).padding(.horizontal, 12).background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
							if let found { Button { onSelectDish(found) } label: { row }.buttonStyle(.plain) } else { row }
						}
					}
				}
			}
		}
		.toolbar {
			ToolbarItem(placement: .bottomBar) {
				HStack(spacing: 0) {
					toolbarAction(icon: isFav ? "heart.fill" : "heart", label: "收藏", color: .red, isOn: isFav) { viewModel.toggleFavorite(dish) }; Divider().frame(height: 24)
					toolbarAction(icon: isChecked ? "checkmark.circle.fill" : "checkmark.circle", label: "打卡", color: .green, isOn: isChecked) { viewModel.toggleCheckIn(dish) }; Divider().frame(height: 24)
					toolbarAction(icon: "arrow.triangle.turn.up.right.circle", label: availableNavigation == nil ? "暂无导航" : "出发", color: .accentColor, isOn: false) { showNavSheet = true }.disabled(availableNavigation == nil)
				}
			}
		}
		.sheet(isPresented: $showFullMenu) { modalListSheet(title: "菜单", detents: [.medium], dismiss: { showFullMenu = false }) { List(Array(dish.prices.enumerated()), id: \.offset) { _, item in VStack(alignment: .leading, spacing: 4) { Text(item.name).frame(maxWidth: .infinity, alignment: .leading); Text(item.price).foregroundColor(.accentColor).frame(maxWidth: .infinity, alignment: .leading) } } } }
		.sheet(item: $selectedImage) { AppImageViewer(title: dish.displayName, imageURLs: $0.urls, initialIndex: $0.index) }
		.sheet(isPresented: $showPhoneSheet) {
			modalListSheet(title: "联系电话", detents: [.medium], dismiss: { showPhoneSheet = false }) {
				List(dish.phones, id: \.self) { phone in let d = phone.filter { $0.isNumber || $0 == "+" }; if !d.isEmpty, let u = URL(string: "tel:\(d)") { Link(destination: u) { Label(phone, systemImage: "phone.fill") } } else { Text(phone) } }
			}
		}
		.confirmationDialog("导航", isPresented: $showNavSheet) {
			if let nav = availableNavigation {
				if !nav.amap.isEmpty, let url = URL(string: nav.amap) { Button("高德地图") { UIApplication.shared.open(url) } }
				if !nav.baidu.isEmpty, let url = URL(string: nav.baidu) { Button("百度地图") { UIApplication.shared.open(url) } }
			}
			Button("取消", role: .cancel) {}
		}
	}
	private func toolbarAction(icon: String, label: String, color: Color, isOn: Bool, action: @escaping () -> Void) -> some View {
		Button(action: action) { VStack(spacing: 4) { Image(systemName: icon).font(.system(size: 20)); Text(label).font(.caption2) }.frame(maxWidth: .infinity).padding(.vertical, 6).foregroundColor(isOn ? color : .secondary) }
	}
}
struct SnackDetailSheet: View {
	let snack: SnackItem; @ObservedObject var viewModel: XiamenViewModel; @Environment(\.dismiss) private var dismiss
	@State private var showImageViewer = false; @State private var selectedDish: DishItem?
	private var viewerImageURLs: [String] { [snack.posterUrl, snack.imageUrl].compactMap { $0 }.filter { !$0.isEmpty } }
	var body: some View {
		detailSheetShell(heroURL: viewerImageURLs.first, fallbackIcon: "fork.knife", onTapHero: { showImageViewer = true }, dismiss: dismiss) {
			Text(snack.name ?? "未知小吃").font(.title2.bold())
			if let intro = snack.intro, !intro.isEmpty { Text(intro).font(.subheadline).foregroundColor(.secondary) }
			if let reviews = snack.reviews, !reviews.isEmpty { reviewList(title: "评价", reviews: reviews) }
			if !snack.shops.isEmpty { DishGridSection(title: "憨推店铺", dishes: snack.shops, font: .headline, horizontalPadding: 0) { selectedDish = $0 } }
			if !snack.mgShops.isEmpty { DishGridSection(title: "毛推店铺", dishes: snack.mgShops, font: .headline, horizontalPadding: 0) { selectedDish = $0 } }
		}
		.sheet(isPresented: $showImageViewer) { AppImageViewer(title: snack.name ?? "小吃", imageURLs: viewerImageURLs) }
		.sheet(item: $selectedDish) { StoreDetailSheet(dish: $0, viewModel: viewModel) { selectedDish = $0 } }
	}
}
private extension View { func xiamenCard(_ r: CGFloat) -> some View { background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: r, style: .continuous)) } }
@discardableResult private func openExternalURL(_ urlString: String?) -> Bool { guard let urlString, !urlString.isEmpty, let url = URL(string: urlString) else { return false }; UIApplication.shared.open(url); return true }
private func twoColumns(_ s: CGFloat, minimum: CGFloat = 10) -> [GridItem] { [GridItem(.flexible(minimum: minimum), spacing: s), GridItem(.flexible(minimum: minimum), spacing: s)] }
private func xiamenScroll<C: View>(alignment: HorizontalAlignment = .center, spacing: CGFloat = 16, @ViewBuilder content: () -> C) -> some View { ScrollView { VStack(alignment: alignment, spacing: spacing) { content(); Spacer(minLength: 20) }.padding(.vertical, 12) }.themedPageBackground() }
private func guideHeader(_ title: LocalizedStringKey, subtitle: LocalizedStringKey) -> some View { VStack(alignment: .leading, spacing: 6) { Text(title).font(.title.bold()); Text(subtitle).font(.subheadline).foregroundColor(.secondary) }.padding(.horizontal, 16) }
@ViewBuilder private func remoteFillImage(_ urlString: String?, fallbackIcon: String?, iconSize: CGFloat = 28) -> some View {
	if let urlString, !urlString.isEmpty, let url = URL(string: urlString) { WebImage(url: url).resizable().indicator(.activity).scaledToFill() }
	else { Color(.systemGray5).overlay { if let fallbackIcon { Image(systemName: fallbackIcon).font(.system(size: iconSize)).foregroundColor(.secondary) } } }
}
private func detailSheetShell<C: View>(heroURL: String?, fallbackIcon: String, onTapHero: @escaping () -> Void, dismiss: DismissAction, @ViewBuilder content: () -> C) -> some View {
	NavigationStack {
		ScrollView {
			VStack(spacing: 0) {
				GeometryReader { remoteFillImage(heroURL, fallbackIcon: fallbackIcon, iconSize: 48).frame(width: $0.size.width, height: 260).clipped() }.frame(height: 260).onTapGesture(perform: onTapHero)
				VStack(alignment: .leading, spacing: 20) { content() }.padding(16)
			}
		}.themedPageBackground().navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
	}
}
private func reviewList(title: LocalizedStringKey, reviews: [String]) -> some View {
	VStack(alignment: .leading, spacing: 8) {
		Text(title).font(.headline)
		ForEach(reviews, id: \.self) { r in
			let p = r.split(separator: ":", maxSplits: 1)
			VStack(alignment: .leading, spacing: 2) { if p.count == 2 { Text(String(p[0])).font(.subheadline.weight(.semibold)); Text(String(p[1])).font(.subheadline).foregroundColor(.secondary) } else { Text(r).font(.subheadline).foregroundColor(.secondary) } }.padding(.vertical, 4)
		}
	}
}
private func modalListSheet<C: View>(title: LocalizedStringKey, detents: Set<PresentationDetent>, dismiss: @escaping () -> Void, @ViewBuilder content: () -> C) -> some View {
	NavigationStack { content().themedPageBackground().navigationTitle(title).navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭", action: dismiss) } } }.presentationDetents(detents)
}
private struct CategorizedDishSections: View {
	let dishes: [DishItem]; let orderedCategories: [String]?; let onSelect: (DishItem) -> Void
	var body: some View {
		let grouped = Dictionary(grouping: dishes, by: { $0.category.trimmingCharacters(in: .whitespaces) }), categories = orderedCategories ?? grouped.keys.filter { !$0.isEmpty }.sorted()
		let known = Set(categories), other = dishes.filter { let c = $0.category.trimmingCharacters(in: .whitespaces); return c.isEmpty || !known.contains(c) }
		ForEach(categories, id: \.self) { cat in if let list = grouped[cat], !list.isEmpty { DishGridSection(title: LocalizedStringKey(cat), dishes: list, onSelect: onSelect) } }
		if !other.isEmpty { DishGridSection(title: "其他", dishes: other, onSelect: onSelect) }
	}
}
private struct DishGridSection: View {
	let title: LocalizedStringKey; let dishes: [DishItem]; var font: Font = .title3.bold(); var horizontalPadding: CGFloat = 16; let onSelect: (DishItem) -> Void
	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			Text(title).font(font).padding(.horizontal, horizontalPadding)
			LazyVGrid(columns: twoColumns(12), spacing: 12) { ForEach(dishes.openStoresFirst()) { d in DishCardView(dish: d).onTapGesture { onSelect(d) } } }.padding(.horizontal, horizontalPadding)
		}
	}
}
struct SnackCardView: View {
	let snack: SnackItem
	var body: some View { VStack(alignment: .leading, spacing: 8) { remoteFillImage(snack.imageUrl, fallbackIcon: "fork.knife").frame(width: 140, height: 140).clipShape(RoundedRectangle(cornerRadius: 12)); Text(snack.name ?? "").font(.subheadline.weight(.semibold)).lineLimit(1).marquee() }.frame(width: 140) }
}
struct DishCardView: View {
	let dish: DishItem
	var body: some View {
		VStack(alignment: .leading, spacing: 8) {
			Color.clear.aspectRatio(4 / 3, contentMode: .fit).overlay { remoteFillImage(dish.image, fallbackIcon: "photo", iconSize: 18) }.clipShape(RoundedRectangle(cornerRadius: 12))
			VStack(alignment: .leading, spacing: 2) {
				Text(dish.displayName).font(.subheadline.weight(.semibold)).lineLimit(2)
				if dish.closureStatus == .closed { Text("已关闭").font(.caption).foregroundStyle(.secondary) }
				if dish.star_rating > 0 { HStack(spacing: 1) { ForEach(0..<min(dish.star_rating, 5), id: \.self) { _ in Image(systemName: "star.fill").font(.system(size: 9)).foregroundColor(.yellow) } } }
				if !dish.address.isEmpty { Text(dish.address).font(.caption).foregroundColor(.secondary).lineLimit(1).marquee() }
			}.frame(maxWidth: .infinity, alignment: .leading)
		}.frame(maxWidth: .infinity).opacity(dish.closureStatus == .closed ? 0.65 : 1)
	}
}
