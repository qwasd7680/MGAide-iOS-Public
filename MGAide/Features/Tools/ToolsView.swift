import SwiftUI

struct ToolsView: View {
    @EnvironmentObject private var appModel: AppModel
    @Environment(\.locale) private var locale
    @StateObject private var eventModel = EventViewModel()
    @StateObject private var articleModel = ArticleRecViewModel()
    private static let gregorian = Calendar(identifier: .gregorian)

    var body: some View {
        NavigationStack {
            List {
                ForEach(ToolDestination.Category.allCases, id: \.self) { category in
                    Section {
                        ForEach(ToolDestination.byCategory[category] ?? []) { tool in
                            NavigationLink(value: tool) {
                                Label {
                                    HStack {
                                        Text(LocalizedStringKey(tool.rawValue)); Spacer(minLength: 8); trailingBadge(for: tool)
                                    }.padding(.leading, 2)
                                } icon: { ToolIcon(tool: tool) }.padding(.vertical, 3)
                            }
                        }
                    } header: { Text(LocalizedStringKey(category.rawValue)).textCase(nil) }
                }
            }
            .listStyle(.insetGrouped).navigationTitle("工具")
            .navigationDestination(for: ToolDestination.self) { tool in
                switch tool {
                case .events: EventInfoView(model: eventModel)
                case .articles: ArticleRecView(model: articleModel)
                default: tool.destination
                }
            }
            .task { await eventModel.load(using: appModel.apiClient) }
            .task { await articleModel.load(using: appModel.apiClient) }
        }
    }

    @ViewBuilder
    private func trailingBadge(for tool: ToolDestination) -> some View {
        if tool == .events, let status = latestEventStatus {
            Text(verbatim: status).font(.subheadline).foregroundStyle(.secondary)
        } else if tool == .articles, let date = latestArticleDate {
            Group {
                if Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year) { Text(date, format: .dateTime.month().day().locale(locale)) }
                else { Text("今年暂无新文章") }
            }.font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private var latestEventStatus: String? {
        eventModel.events.compactMap { e -> (Date, String)? in
            guard !e.status.isEmpty, let date = Self.feedDate(e.date) else { return nil }
            return (date, e.status)
        }.max { $0.0 < $1.0 }?.1
    }

    private var latestArticleDate: Date? { articleModel.articles.compactMap { Self.feedDate($0.date) }.max() }

    private static func feedDate(_ raw: String) -> Date? {
        let p = raw.split(whereSeparator: { !$0.isNumber }).prefix(3).compactMap { Int($0) }
        guard p.count == 3, (1000...9999).contains(p[0]), (1...12).contains(p[1]), (1...31).contains(p[2]) else { return nil }
        let d = DateComponents(year: p[0], month: p[1], day: p[2])
        return d.isValidDate(in: gregorian) ? gregorian.date(from: d) : nil
    }
}

private struct ToolIcon: View {
    let tool: ToolDestination
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 32
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: side * 0.26, style: .continuous).fill(tool.color.opacity(0.13))
            if let name = tool.imageName { Image(name).resizable().scaledToFit().padding(4) }
            else { Image(systemName: tool.systemImage).font(.body.weight(.semibold)).foregroundStyle(tool.color) }
        }.frame(width: side, height: side).accessibilityHidden(true)
    }
}

enum ToolDestination: String, CaseIterable, Identifiable {
    case xiamen = "厦门", danmaku = "手持弹幕", events = "活动情报", radar = "雷达"
    case gallery = "图库", market = "资源市场", sounds = "响铃音效"
    case club = "毛怪俱乐部", groups = "群聊推荐"
    case memorials = "纪念日", live = "直播小组件", wiki = "百科", links = "相关链接", articles = "文章推荐"

    enum Category: String, CaseIterable { case offline = "线下", works = "作品", community = "交流", hanser = "Hanser", device = "设备" }

    static let byCategory = Dictionary(grouping: allCases, by: \.category)
    var id: Self { self }
    var category: Category { meta.0 }; var systemImage: String { meta.1 }; var imageName: String? { meta.2 }; var color: Color { meta.3 }

    private var meta: (Category, String, String?, Color, String) {
        switch self {
        case .xiamen: (.offline, "map.fill", nil, .blue, "xiamen 地图 美食 鼓浪屿 巡游")
        case .danmaku: (.offline, "textformat.size.larger", nil, .purple, "danmaku 应援 举牌 弹幕设置 marquee")
        case .events: (.offline, "calendar.badge.exclamationmark", nil, .green, "演出 event")
        case .radar: (.offline, "dot.radiowaves.up.forward", nil, .cyan, "附近 聊天 radar")
        case .memorials: (.offline, "calendar.badge.clock", nil, .pink, "日历 倒计时 农历 节日")
        case .sounds: (.device, "waveform", nil, .purple, "铃声 充电 断电 提示音 快捷指令 ringtone shortcuts")
        case .gallery: (.works, "photo.on.rectangle.angled", nil, .orange, "fanart 同人 壁纸 绘画 相册")
        case .market: (.works, "storefront.fill", nil, .red, "market 下载")
        case .club: (.community, "person.3", "MaoGuaiClub", .cyan, "club 弹幕组")
        case .groups: (.community, "bubble.left.and.bubble.right", nil, .green, "qq群 加群")
        case .live: (.hanser, "play.rectangle.on.rectangle.fill", nil, .purple, "直播监听 开播提醒 哔哩哔哩 widget")
        case .wiki: (.hanser, "book.fill", nil, .brown, "wiki 百科全书")
        case .links: (.hanser, "link", nil, .gray, "links 社交账号")
        case .articles: (.hanser, "text.book.closed.fill", nil, .indigo, "文章 阅读")
        }
    }

    func matches(query: String, language: AppLanguage) -> Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return false }
        return [rawValue, language.text(rawValue), language.text(category.rawValue), meta.4].contains { $0.localizedStandardContains(term) }
    }

    @ViewBuilder
    var destination: some View {
        switch self {
        case .xiamen: XiamenView()
        case .danmaku: HandheldDanmakuView()
        case .sounds: DeviceSoundsView()
        case .events: EventInfoView()
        case .radar: RadarView()
        case .gallery: GalleryView()
        case .market: MarketView()
        case .club: ClubView()
        case .groups: GroupRecView()
        case .memorials: MemorialDayView()
        case .live: LiveMonitorView()
        case .wiki: WikiView()
        case .links: LinksView()
        case .articles: ArticleRecView()
        }
    }
}
