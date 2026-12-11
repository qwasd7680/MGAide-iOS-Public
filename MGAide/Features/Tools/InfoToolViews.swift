import SwiftUI

struct MarketResourceItem: Codable, Identifiable, Hashable {
	let title, date, version, author, workicon, downloadUrl, jumplink, description, type: String
	let packname: String?; let previewImages, tags: [String]; let source, morelink: String?
	var id: String { "\(title)|\(version)|\(downloadUrl)" }
	var appStoreURL: URL? {
		let pkg = packname?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
		return (pkg == "com.hanser.club" || (pkg.isEmpty && type == "手机程序" && title == "毛怪俱乐部")) ? URL(string: "https://apps.apple.com/cn/app/毛怪俱乐部/id1629355491") : nil
	}
}
struct EventResponse: Codable { let events: [EventData] }
struct EventData: Codable, Identifiable, Hashable { let name, location, date, status: String; let link: [EventLink]?; let tips: [EventTip]?; var id: String { "\(name)|\(date)" } }
struct EventLink: Codable, Identifiable, Hashable { let ltitle, ltag, llink: String; var id: String { llink } }
struct EventTip: Codable, Hashable { let ttype, tcontent: String }
struct ArticleResponse: Codable { let Text: [ArticleItem] }
struct ArticleItem: Codable, Identifiable, Hashable { let title, author, date, tag, sourcelink, cover: String; let link: [String]; let source: String?; var id: String { "\(title)|\(author)|\(date)" } }

private func normalizedURL(_ raw: String) -> URL? {
	let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
	return s.isEmpty ? nil : URL(string: (s.hasPrefix("http://") || s.hasPrefix("https://")) ? s : "https://\(s)")
}
private extension View {
	func toolCard(_ r: CGFloat = 20) -> some View { background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: r, style: .continuous)) }
	func toolPage(_ title: LocalizedStringKey, inline: Bool = true) -> some View { themedPageBackground().navigationTitle(title).navigationBarTitleDisplayMode(inline ? .inline : .automatic) }
	func toolPage(verbatim title: String, inline: Bool = true) -> some View { themedPageBackground().navigationTitle(title).navigationBarTitleDisplayMode(inline ? .inline : .automatic) }
}
struct InfoCard<Content: View>: View {
	let title: LocalizedStringKey; @ViewBuilder let content: () -> Content
	var body: some View { VStack(alignment: .leading, spacing: 12) { Text(title).font(.title3.bold()); content() }.font(.subheadline).frame(maxWidth: .infinity, alignment: .leading).padding(16).toolCard() }
}
struct InfoLine: View {
	let title, value: LocalizedStringKey
	var body: some View { VStack(alignment: .leading, spacing: 4) { Text(title).fontWeight(.semibold); Text(value).foregroundStyle(.secondary).textSelection(.enabled) } }
}
struct ToolActionRow: View {
	let title: LocalizedStringKey; var detail: LocalizedStringKey? = nil; var icon = "chevron.right"; var cornerRadius: CGFloat = 20; var padding: CGFloat = 16
	var body: some View {
		HStack {
			VStack(alignment: .leading, spacing: 4) { Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary); if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) } }
			Spacer(); Image(systemName: icon).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
		}.padding(padding).toolCard(cornerRadius)
	}
}
@MainActor class TTLListViewModel<Item>: ObservableObject {
	@Published var items: [Item] = []; @Published var isLoading = false; @Published var errorMessage: String?
	private var lastLoaded: TimeInterval?
	func loadTTL(_ fetch: () async throws -> [Item]) async {
		guard !isLoading else { return }
		if let lastLoaded, ProcessInfo.processInfo.systemUptime - lastLoaded < 600 { return }
		isLoading = true; errorMessage = nil
		do { items = try await fetch(); lastLoaded = ProcessInfo.processInfo.systemUptime } catch { errorMessage = error.localizedDescription }
		isLoading = false
	}
}
@MainActor final class EventViewModel: TTLListViewModel<EventData> {
	var events: [EventData] { get { items } set { items = newValue } }
	func load(using api: APIClientProtocol) async { await loadTTL { try await api.fetchEvents() } }
}
@MainActor final class ArticleRecViewModel: TTLListViewModel<ArticleItem> {
	var articles: [ArticleItem] { get { items } set { items = newValue } }
	func load(using api: APIClientProtocol) async { await loadTTL { try await api.fetchArticleRecommendations() } }
}
private struct TTLListScreen<VM: TTLListViewModel<Item>, Item, Content: View>: View {
	@ObservedObject var viewModel: VM; @EnvironmentObject private var appModel: AppModel
	let title: LocalizedStringKey; let load: (VM, APIClientProtocol) async -> Void; @ViewBuilder let content: ([Item]) -> Content
	var body: some View {
		AsyncResourceContainer(isLoading: viewModel.isLoading, isEmpty: viewModel.items.isEmpty, errorMessage: viewModel.errorMessage, loadingTitle: "加载中…", errorTitle: "加载失败", onRetry: { Task { await load(viewModel, appModel.apiClient) } }) { content(viewModel.items) }
			.toolPage(title).task { await load(viewModel, appModel.apiClient) }
	}
}
@ViewBuilder private func tagChips(_ raw: String) -> some View {
	let tags = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
	if !tags.isEmpty { HStack(spacing: 6) { ForEach(tags, id: \.self) { Text($0).font(.caption2.weight(.bold)).padding(.horizontal, 8).padding(.vertical, 3).background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous)).foregroundStyle(Color.accentColor) } } }
}
private func remoteThumb(_ url: URL?, showErrorIcon: Bool = false) -> some View {
	AsyncImage(url: url) { p in
		if let img = p.image { img.resizable().scaledToFill() }
		else { Color.secondary.opacity(0.12).overlay { if showErrorIcon && p.error != nil { Image(systemName: "photo").foregroundStyle(.secondary) } else { ProgressView() } } }
	}
}
private func marketRowLink(_ item: MarketResourceItem) -> some View {
	NavigationLink { MarketDetailView(item: item) } label: {
		HStack(spacing: 12) {
			remoteThumb(normalizedURL(item.workicon), showErrorIcon: true).frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
			VStack(alignment: .leading, spacing: 3) {
				Text(item.title).font(.headline).foregroundStyle(.primary).lineLimit(1).marquee()
				Text("作者 : \(item.author.isEmpty ? "Unknown" : item.author)").font(.caption).foregroundStyle(.secondary).lineLimit(1).marquee()
			}
			Spacer(); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
		}.padding(12).toolCard(16)
	}.buttonStyle(.plain)
}
struct MarketView: View {
	@StateObject private var vm = AsyncResourceViewModel<MarketResourceItem>()
	@EnvironmentObject private var appModel: AppModel
	var body: some View {
		AsyncResourceContainer(isLoading: vm.isLoading, isEmpty: vm.items.isEmpty, errorMessage: vm.errorMessage, loadingTitle: "加载中…", errorTitle: "加载失败", onRetry: { Task { await vm.load(force: true) { try await appModel.apiClient.fetchMarketResources() } } }) {
			let grouped = Dictionary(grouping: vm.items, by: \.type)
			let orderedKeys: [String] = { var s = grouped.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }; if let i = s.firstIndex(of: "手机程序") { s.insert(s.remove(at: i), at: 0) }; return s }()
			ScrollView {
				LazyVStack(alignment: .leading, spacing: 24) {
					ForEach(orderedKeys, id: \.self) { type in
						let list = grouped[type] ?? []
						VStack(alignment: .leading, spacing: 10) {
							HStack {
								Text(type).font(.title3.bold()); Spacer()
								NavigationLink { MarketCategoryView(title: type, items: list) } label: { HStack(spacing: 2) { Text("查看全部"); Image(systemName: "chevron.right") }.font(.subheadline).foregroundStyle(.secondary) }
							}.padding(.horizontal, 20)
							VStack(spacing: 10) { ForEach(Array(list.sorted { $0.date > $1.date }.prefix(4))) { marketRowLink($0) } }.padding(.horizontal, 20)
						}
					}
				}.padding(.vertical, 12)
			}
		}.toolPage("资源市场", inline: false).task { await vm.load { try await appModel.apiClient.fetchMarketResources() } }
	}
}
struct MarketCategoryView: View {
	let title: String; let items: [MarketResourceItem]
	var body: some View { ScrollView { LazyVStack(spacing: 10) { ForEach(items.sorted { $0.date > $1.date }) { marketRowLink($0) } }.padding(20) }.toolPage(verbatim: title) }
}
struct MarketDetailView: View {
	let item: MarketResourceItem; @Environment(\.openURL) private var openURL
	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 18) {
				HStack(spacing: 16) {
					remoteThumb(normalizedURL(item.workicon)).frame(width: 72, height: 72).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
					VStack(alignment: .leading, spacing: 4) { Text(item.title).font(.title2.bold()).lineLimit(2); Text("版本 : \(item.version.isEmpty ? "Unknown" : item.version)").font(.subheadline).foregroundStyle(.secondary) }
					Spacer()
					if let storeURL = item.appStoreURL {
						Link("App Store", destination: storeURL).buttonStyle(.bordered).contextMenu { Button("复制链接", systemImage: "doc.on.doc") { UIPasteboard.general.url = storeURL } }
					} else {
						let actionURL = !item.jumplink.isEmpty ? item.jumplink : item.downloadUrl
						if !actionURL.isEmpty { Button { if let url = normalizedURL(actionURL) { openURL(url) } } label: { Image(systemName: item.jumplink.isEmpty ? "arrow.down.circle" : "arrow.up.right.square").font(.title3) }.buttonStyle(.bordered) }
					}
				}.padding(.horizontal, 20)
				if !item.description.isEmpty { VStack(alignment: .leading, spacing: 8) { Text("简介").font(.headline); Text(item.description).font(.subheadline).foregroundStyle(.secondary).lineSpacing(4) }.padding(.horizontal, 20) }
				if !item.previewImages.isEmpty {
					VStack(alignment: .leading, spacing: 8) {
						Text("预览图").font(.headline).padding(.horizontal, 20)
						ScrollView(.horizontal, showsIndicators: false) {
							HStack(spacing: 12) { ForEach(Array(item.previewImages.enumerated()), id: \.offset) { _, u in remoteThumb(normalizedURL(u)).frame(width: 240, height: 160).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)) } }.padding(.horizontal, 20)
						}
					}
				}
				VStack(alignment: .leading, spacing: 8) {
					Text("更多信息").font(.headline)
					infoRow("作者", item.author.isEmpty ? "Unknown" : item.author); infoRow("日期", item.date.isEmpty ? "Unknown" : item.date)
					if !item.tags.isEmpty { infoRow("标签", item.tags.joined(separator: ", ")) }
					if let s = item.source, !s.isEmpty { infoRow("来源", "打开链接", url: s) }
					if let m = item.morelink, !m.isEmpty { infoRow("更多内容", "查看详情", url: m) }
				}.padding(.horizontal, 20)
			}.padding(.vertical, 16)
		}.toolPage(verbatim: item.title)
	}
	@ViewBuilder private func infoRow(_ label: LocalizedStringKey, _ value: String, url: String? = nil) -> some View {
		let row = HStack(alignment: .firstTextBaseline) { Text(label).foregroundStyle(.secondary); Spacer(); Text(value).multilineTextAlignment(.trailing).foregroundStyle(url != nil ? .blue : .primary); if url != nil { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary) } }.font(.subheadline)
		if let url { Button { if let target = normalizedURL(url) { openURL(target) } } label: { row }.buttonStyle(.plain) } else { row }
	}
}
struct WikiView: View {
	private static let sections: [(String, [(String, String)])] = [
		("简要信息", [
			("本名", "Hanser\nwork > worker\nhandsome > hanser"), ("别名", "小天使、憨八嘎、憨色、烤箱、陈小只、黑道千金、著名作词人、陈阿姨(会被小天使心里骂傻逼的"),
			("特征", "棕发，Doge安全裤"), ("身高", "155.5"), ("生日", "1992.5.15"), ("职业", "配音/唱见/直播"), ("籍贯", "江西抚州(现居厦门)"),
			("粉丝昵称 及 缘由", "毛怪 hanser直播中提到每个人的肚子上是否都有一条线。粉丝发问：难道不是一条毛吗？被吐槽是毛怪，然后这个称呼就成为了粉丝昵称。")
		]),
		("直播", [
			("时间", "原: 周一、三、五\n现: 每月保底一次"), ("积分", "下载毛怪俱乐部，置顶帖有得分介绍，可用于兑换周边"),
			("回看", "2017.10.29到2018.03.02\nb站@Rayzggz\n\n2018.03.02到 至今\nb站@hanser的aisaka\n\n2018.10.21到 至今\nb站@Hanser直播高能精剪")
		])
	]
	var body: some View {
		ScrollView {
			VStack(spacing: 16) {
				Image("HanserChi").resizable().scaledToFit().frame(maxWidth: .infinity).frame(height: 240).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
				Text("画师：HCI").font(.caption2).foregroundStyle(.secondary)
				ForEach(Self.sections, id: \.0) { title, rows in InfoCard(title: LocalizedStringKey(title)) { ForEach(rows, id: \.0) { InfoLine(title: LocalizedStringKey($0.0), value: LocalizedStringKey($0.1)) } } }
				Link(destination: URL(string: "https://mzh.moegirl.org.cn/Hanser")!) { ToolActionRow(title: "前往 mzh.moegirl.org.cn/Hanser 查看更多", icon: "arrow.up.right") }.buttonStyle(.plain)
			}.padding(20)
		}.toolPage("百科")
	}
}
struct LinksView: View {
	private static let categories: [(String, [(String, String)])] = [
		("社交媒体", [("Hanser 微博", "https://m.weibo.cn/u/1782536741"), ("微博超话", "https://m.weibo.cn/p/100808bb3bdea1fba9b8b940c3cb788d3f0aae/super_index"), ("Hanser B站", "https://m.bilibili.com/space/11073"), ("抖音主页", "https://v.douyin.com/6y1kCxC/")]),
		("直播平台", [("YY直播间", "https://www.yy.com/share/i/v2?sharedOid=B1B38CACC1F6A6BEB068BEC2C0643185&sid=25505055&ssid=2682496224&timestamp=1684410&version=8.24.1&edition=1&platform=5&config_id=266&userUid=5396DF6447A2DF8C33BC3040518D349A")]),
		("音乐平台", [("网易云", "https://y.music.163.com/m/artist?id=1049179"), ("QQ音乐", "https://y.qq.com/n/ryqq/singer/000c2vQb13oq5I"), ("5Sing", "http://5sing.kugou.com/topic/share/user/#/?userid=3658041"), ("荔枝FM", "https://m.lizhi.fm/vod/user/12637445"), ("Dizzylab专辑网", "https://www.dizzylab.net/l/%E6%86%A8%E5%8E%9A%E7%9A%84%E5%8E%82%E7%89%8C/")]),
		("资料百科", [("萌娘百科", "https://mzh.moegirl.org.cn/Hanser"), ("360百科", "https://m.baike.so.com/doc/7730832-8004927.html")]),
		("其他", [("中配银魂", "https://hanser.fun/zpyh/")])
	]
	var body: some View {
		ScrollView {
			LazyVStack(alignment: .leading, spacing: 18) {
				ForEach(Self.categories, id: \.0) { name, items in
					VStack(alignment: .leading, spacing: 8) {
						Text(name).font(.headline).padding(.horizontal, 20)
						VStack(spacing: 8) { ForEach(items, id: \.1) { item in Link(destination: URL(string: item.1)!) { ToolActionRow(title: LocalizedStringKey(item.0), icon: "arrow.up.right", cornerRadius: 16, padding: 14) }.buttonStyle(.plain) } }.padding(.horizontal, 20)
					}
				}
			}.padding(.vertical, 12)
		}.toolPage("相关链接")
	}
}
struct EventInfoView: View {
	@StateObject private var viewModel: EventViewModel
	init(model: EventViewModel? = nil) { _viewModel = StateObject(wrappedValue: model ?? EventViewModel()) }
	var body: some View {
		TTLListScreen(viewModel: viewModel, title: "活动情报", load: { await $0.load(using: $1) }) { events in ScrollView { LazyVStack(spacing: 12) { ForEach(events) { eventCard($0) } }.padding(20) } }
	}
	private func eventCard(_ event: EventData) -> some View {
		let validLinks = event.link?.filter { !$0.llink.isEmpty } ?? [], color: Color = event.status == "已结束" ? .secondary : (event.status == "即将开始" ? .orange : (event.status == "进行中" ? .green : .red))
		return VStack(alignment: .leading, spacing: 10) {
			HStack(alignment: .top, spacing: 10) {
				Text(event.name).font(.title3.bold()).lineLimit(2); Spacer()
				Text(event.status).font(.caption.weight(.bold)).padding(.horizontal, 12).padding(.vertical, 6)
					.background(event.status == "已结束" ? Color(.systemGray5) : color.opacity(0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous)).foregroundStyle(event.status == "已结束" ? .secondary : color)
			}
			Label(event.location, systemImage: "location").font(.subheadline).foregroundStyle(.secondary)
			Label(event.date, systemImage: "calendar").font(.subheadline).foregroundStyle(.secondary)
			if let tips = event.tips, !tips.isEmpty {
				VStack(alignment: .leading, spacing: 6) {
					ForEach(tips, id: \.self) { tip in
						HStack(alignment: .top, spacing: 8) {
							Circle().fill(Color.accentColor).frame(width: 6, height: 6).padding(.top, 6)
							VStack(alignment: .leading, spacing: 2) { if !tip.ttype.isEmpty { Text(tip.ttype).font(.caption.weight(.bold)).foregroundStyle(Color.accentColor) }; Text(tip.tcontent).font(.subheadline).foregroundStyle(.secondary) }
						}
					}
				}
			}
			if !validLinks.isEmpty {
				NavigationLink { EventLinkListView(eventName: event.name, links: validLinks) } label: {
					Text("查看更多资讯").font(.subheadline.weight(.bold)).frame(maxWidth: .infinity).padding(.vertical, 12).background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
				}.buttonStyle(.plain)
			}
		}.padding(16).frame(maxWidth: .infinity, alignment: .leading).toolCard()
	}
}
struct EventLinkListView: View {
	let eventName: String; let links: [EventLink]; @Environment(\.openURL) private var openURL
	var body: some View {
		ScrollView {
			LazyVStack(spacing: 10) {
				ForEach(links) { link in
					Button { if let url = normalizedURL(link.llink) { openURL(url) } } label: {
						HStack { VStack(alignment: .leading, spacing: 6) { Text(link.ltitle).font(.headline).foregroundStyle(.primary); tagChips(link.ltag) }; Spacer(); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary) }.padding(14).toolCard(16)
					}.buttonStyle(.plain)
				}
			}.padding(20)
		}.toolPage(verbatim: eventName)
	}
}
struct ArticleRecView: View {
	@StateObject private var viewModel: ArticleRecViewModel; @State private var viewerItem: ViewerItem?
	init(model: ArticleRecViewModel? = nil) { _viewModel = StateObject(wrappedValue: model ?? ArticleRecViewModel()) }
	private static let trimSet = CharacterSet(charactersIn: "` ")
	private struct ViewerItem: Identifiable { let id = UUID(); let title: String; let imageURLs: [String]; let sourceLink: String? }
	var body: some View {
		TTLListScreen(viewModel: viewModel, title: "文章推荐", load: { await $0.load(using: $1) }) { articles in ScrollView { LazyVStack(spacing: 12) { ForEach(articles) { articleCard($0) } }.padding(.vertical, 12) } }
			.sheet(item: $viewerItem) { AppImageViewer(title: $0.title, imageURLs: $0.imageURLs, sourceLink: $0.sourceLink, verticalMode: true) }
	}
	private func articleCard(_ article: ArticleItem) -> some View {
		let source = article.sourcelink.trimmingCharacters(in: Self.trimSet)
		return VStack(alignment: .leading, spacing: 12) {
			if !article.cover.isEmpty, let url = URL(string: article.cover.trimmingCharacters(in: Self.trimSet)) { remoteThumb(url).frame(maxWidth: .infinity).frame(height: 160).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)) }
			Text(article.title).font(.headline).lineLimit(2); HStack(spacing: 8) { Text(article.author); Text(article.date); Spacer() }.font(.caption).foregroundStyle(.secondary); tagChips(article.tag)
		}.padding(16).frame(maxWidth: .infinity, alignment: .leading).toolCard(16).padding(.horizontal, 16).contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
		.onTapGesture { let urls = article.link.map { $0.trimmingCharacters(in: Self.trimSet) }.filter { !$0.isEmpty }; if !urls.isEmpty { viewerItem = ViewerItem(title: article.title, imageURLs: urls, sourceLink: source) } }
		.contextMenu { Button { if let url = URL(string: source) { UIApplication.shared.open(url) } } label: { Label("查看原文", systemImage: "safari") } }
	}
}
struct AppImageViewer: View {
	let title: String; let imageURLs: [String]; var sourceLink: String? = nil; var verticalMode = false
	@Environment(\.dismiss) private var dismiss; @State private var currentIndex: Int
	init(title: String, imageURLs: [String], sourceLink: String? = nil, verticalMode: Bool = false, initialIndex: Int = 0) {
		self.title = title; self.imageURLs = imageURLs; self.sourceLink = sourceLink; self.verticalMode = verticalMode
		_currentIndex = State(initialValue: min(max(initialIndex, 0), max(imageURLs.count - 1, 0)))
	}
	var body: some View {
		NavigationStack {
			ZStack {
				Color.black.ignoresSafeArea()
				if verticalMode { ScrollView { LazyVStack(spacing: 0) { ForEach(Array(imageURLs.enumerated()), id: \.offset) { _, s in imagePage(s).frame(maxWidth: .infinity) } } } }
				else { TabView(selection: $currentIndex) { ForEach(Array(imageURLs.enumerated()), id: \.offset) { i, s in imagePage(s).tag(i) } }.tabViewStyle(.page(indexDisplayMode: .automatic)) }
			}
			.navigationTitle(title).navigationBarTitleDisplayMode(.inline).toolbarColorScheme(.dark, for: .navigationBar)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { Image(systemName: "xmark").foregroundStyle(.white) } }
				if let sourceLink, !sourceLink.isEmpty, let url = URL(string: sourceLink) { ToolbarItem(placement: .primaryAction) { Link(destination: url) { Image(systemName: "safari").foregroundStyle(.white) } } }
			}
		}.preferredColorScheme(.dark)
	}
	@ViewBuilder private func imagePage(_ urlString: String) -> some View {
		if let url = URL(string: urlString) { AsyncImage(url: url) { p in if let img = p.image { img.resizable().scaledToFit() } else if p.error != nil { ContentUnavailableView("图片加载失败", systemImage: "photo") } else { ProgressView().tint(.white) } } }
	}
}
