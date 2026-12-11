import SwiftUI
import SDWebImageSwiftUI
import SwiftData

struct MineView: View {
	@EnvironmentObject private var appModel: AppModel; @Environment(\.modelContext) private var modelContext
	@Environment(\.dynamicTypeSize) private var typeSize; @Environment(\.colorScheme) private var colorScheme
	@Query(sort: \UserInfoEntity.updatedAt, order: .reverse) private var users: [UserInfoEntity]
	@Query(sort: \BusinessCardProfileEntity.updatedAt, order: .reverse) private var profiles: [BusinessCardProfileEntity]
	@AppStorage("mgaide.mine.widgetOrder") private var layout = MineWidget.encode(MineWidget.initial)
	@State private var sheet: Sheet?; @State private var destination: MineWidget?; @State private var editorText = ""
	@Binding var isLogin: Bool; @Binding var showCardChange: Bool
	private enum Sheet: String, Identifiable { case layout, history, exchangeHistory, cardStyle, residence, message; var id: Self { self } }
	private var visibleWidgets: [MineWidget] { MineWidget.decode(layout) }

	var body: some View {
		let widgets = visibleWidgets
		ScrollView {
			VStack(alignment: .leading, spacing: 24) {
				profileHeader
				VStack(alignment: .leading, spacing: 12) {
					HStack {
						Text("我的小组件").font(.title2.bold()).accessibilityAddTraits(.isHeader); Spacer()
						Button { sheet = .layout } label: { Label("编辑", systemImage: "slider.horizontal.3").font(.subheadline.weight(.semibold)).padding(.horizontal, 6) }.buttonStyle(.bordered).buttonBorderShape(.capsule).accessibilityIdentifier("mine.editWidgets")
					}
					if widgets.isEmpty { Button { sheet = .layout } label: { Label("添加小组件", systemImage: "plus.circle").frame(maxWidth: .infinity).padding() }.buttonStyle(.bordered) }
					else {
						LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : min(2, widgets.count)), spacing: 12) { ForEach(widgets.prefix(2)) { widgetButton($0, featured: true) } }
						if widgets.count > 2 {
							VStack(spacing: 0) { ForEach(widgets.dropFirst(2)) { w in widgetButton(w, featured: false); if w != widgets.last { Divider().padding(.leading, 62) } } }.background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
						}
					}
				}
			}.padding(.horizontal, 20).padding(.vertical, 12).readableContent(maxWidth: 820)
		}
		.background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea()).navigationTitle("我的").navigationBarTitleDisplayMode(.large).toolbar(.visible, for: .navigationBar)
		.toolbar { ToolbarItem(placement: .topBarTrailing) { NavigationLink { SettingView() } label: { Label("设置", systemImage: "gearshape").labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }.accessibilityIdentifier("mine.settings") } }
		.task { _ = try? await appModel.apiClient.getAndPersistUserInfo(in: modelContext) }
		.sheet(item: $sheet) { route in
			switch route {
			case .layout: MineWidgetEditor(layout: $layout); case .history: ListeningHistoryView(); case .exchangeHistory: ExchangeHistoryView()
			case .cardStyle: CardStyleSheet(profileDetails: profiles, modelContext: modelContext); case .residence, .message: profileEditor(route)
			}
		}
		.navigationDestination(item: $destination) { w in
			Group {
				switch w {
				case .favorites: MineFavoritesDestination(); case .offline: SettingsSongCacheView()
				default: EmptyView()
				}
			}.toolbar(.visible, for: .navigationBar)
		}
	}
	private var profileHeader: some View {
		let dark = colorScheme == .dark, ink = dark ? Color.white : Color(red: 0.21, green: 0.13, blue: 0.06), surface = dark ? Color(red: 0.22, green: 0.16, blue: 0.12) : Color(red: 1.0, green: 0.88, blue: 0.65)
		return (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(spacing: 14))) {
			VStack(alignment: .leading, spacing: 6) {
				if let u = users.first {
					Text(u.nickname).font(.title2.bold()); Text("UID \(String(u.uid))").font(.subheadline.monospacedDigit())
					if !u.sign.isEmpty { Text(verbatim: u.sign).font(.subheadline).lineLimit(typeSize.isAccessibilitySize ? nil : 2) }
				} else {
					Text("毛怪俱乐部").font(.title2.bold()); Text("未登录").font(.subheadline).foregroundStyle(ink.opacity(0.78))
					Button { isLogin = true } label: { Text("登录账号").font(.subheadline.bold()).padding(.horizontal, 18).frame(minHeight: 44).foregroundStyle(dark ? Color.black : .white).background(ink, in: Capsule()) }.buttonStyle(.plain).padding(.top, 5).accessibilityIdentifier("mine.login")
				}
			}.foregroundStyle(ink).frame(maxWidth: .infinity, alignment: .leading)
			if let u = users.first {
				ZStack { Circle().fill(ink.opacity(0.12)); Image(systemName: "person.fill").font(.largeTitle).foregroundStyle(ink); if !u.avatar.isEmpty, let url = URL(string: u.avatar) { WebImage(url: url).resizable().scaledToFill() } }
					.frame(width: 72, height: 72).clipShape(Circle()).overlay { Circle().strokeBorder(.white.opacity(0.7), lineWidth: 2) }.accessibilityHidden(true)
			} else if !typeSize.isAccessibilitySize { Image("MaoGuaiClub").resizable().scaledToFit().frame(width: 94, height: 94).accessibilityHidden(true) }
		}.padding(22).frame(maxWidth: .infinity, minHeight: 144, alignment: .leading).background {
			surface.overlay { Image("udb_bg").resizable().scaledToFill().opacity(dark ? 0.18 : 0.78).mask(LinearGradient(colors: [.clear, .white.opacity(0.5), .white], startPoint: .leading, endPoint: .trailing)) }.allowsHitTesting(false)
		}.clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
	}
	private func widgetButton(_ w: MineWidget, featured: Bool) -> some View {
		Button { open(w) } label: {
			if featured {
				VStack(alignment: .leading, spacing: 16) { HStack { widgetIcon(w); Spacer(); Image(systemName: "arrow.up.right").font(.caption.bold()).foregroundStyle(.secondary) }; widgetLabel(w) }
					.frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading).padding(15)
					.background { RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(uiColor: .secondarySystemGroupedBackground)).overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).fill(LinearGradient(colors: [w.tint.opacity(0.15), w.tint.opacity(0.035)], startPoint: .topLeading, endPoint: .bottomTrailing)) } }.contentShape(Rectangle())
			} else {
				HStack(spacing: 12) { widgetIcon(w); widgetLabel(w); Spacer(minLength: 4); Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary) }.padding(.horizontal, 16).frame(minHeight: 56).contentShape(Rectangle())
			}
		}.buttonStyle(.plain).accessibilityIdentifier("mine.widget." + w.rawValue).contextMenu { Button("编辑小组件", systemImage: "slider.horizontal.3") { sheet = .layout } }
	}
	private func widgetIcon(_ w: MineWidget) -> some View { Image(systemName: w.symbol).font(.body.weight(.semibold)).foregroundStyle(w.tint).frame(width: 34, height: 34).background(w.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10)).accessibilityHidden(true) }
	private func widgetLabel(_ w: MineWidget) -> some View {
		VStack(alignment: .leading, spacing: 3) {
			Text(w.title).font(.headline).foregroundStyle(.primary)
			switch w {
			case .residence: profileValue(profiles.first?.residence, placeholder: "填写居住城市"); case .message: profileValue(profiles.first?.message, placeholder: "填写个性留言")
			case .history: MineListeningSummary(); case .favorites: MineFavoritesSummary(); default: EmptyView()
			}
		}.font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
	}
	private func profileValue(_ v: String?, placeholder: LocalizedStringKey) -> Text { if let v, !v.isEmpty { Text(verbatim: v) } else { Text(placeholder) } }
	private func open(_ w: MineWidget) {
		switch w {
		case .favorites, .offline: destination = w
		case .history: sheet = .history
		case .exchange, .cardStyle, .exchangeHistory:
			guard users.first != nil else { isLogin = true; return }
			if w == .exchange { showCardChange = true } else { sheet = w == .cardStyle ? .cardStyle : .exchangeHistory }
		case .residence: editorText = profiles.first?.residence ?? ""; sheet = .residence
		case .message: editorText = profiles.first?.message ?? ""; sheet = .message
		}
	}
	private func profileEditor(_ field: Sheet) -> some View {
		let isMsg = field == .message
		return NavigationStack {
			Form {
				Section {
					TextField(isMsg ? "填写个性留言" : "填写居住城市", text: $editorText, axis: .vertical).lineLimit(1...5)
						.onChange(of: editorText) { _, v in if isMsg, v.count > 20 { editorText = String(v.prefix(20)) } }
				} footer: { if isMsg { Text("\(editorText.count) / 20").monospacedDigit() } }
			}.navigationTitle(isMsg ? "编辑留言" : "编辑居住地址").navigationBarTitleDisplayMode(.inline).toolbar {
				ToolbarItem(placement: .cancellationAction) { Button("取消") { sheet = nil } }
				ToolbarItem(placement: .confirmationAction) {
					Button("保存") {
						let p = profiles.first ?? BusinessCardProfileEntity(); if profiles.isEmpty { modelContext.insert(p) }
						if isMsg { p.message = String(editorText.prefix(20)) } else { p.residence = editorText }; p.updatedAt = .now; sheet = nil
					}
				}
			}
		}.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
	}
}
private struct MineListeningSummary: View { @ObservedObject private var service = ListeningTimeService.shared; var body: some View { Text("今天 \(Int(service.todaySeconds) / 60) 分钟") } }
private struct MineFavoritesSummary: View {
	@Query private var favorites: [FavoriteMusicEntity]; @ObservedObject private var blocking = AppSettings.audioBlocking
	var body: some View { Text("\(favorites.filter { !blocking.filter.excludes(title: $0.title, artist: $0.artist, tag: $0.tag) }.count) 首歌曲") }
}
private struct MineFavoritesDestination: View { @EnvironmentObject private var player: HomeViewModel; var body: some View { LikedMusicView(viewModel: player) } }
enum MineWidget: String, CaseIterable, Identifiable {
	case history, favorites, offline, exchange, exchangeHistory, cardStyle, residence, message
	var id: Self { self }
	static let initial: [Self] = [.history, .favorites, .offline, .exchange, .residence, .message, .cardStyle, .exchangeHistory]
	static func encode(_ widgets: [Self]) -> String { widgets.map(\.rawValue).joined(separator: ",") }
	static func decode(_ value: String) -> [Self] { var seen = Set<Self>(); return value.split(separator: ",").compactMap { Self(rawValue: String($0)) }.filter { seen.insert($0).inserted } }
	private var meta: (title: LocalizedStringKey, symbol: String, tint: Color) {
		switch self {
		case .history: ("听歌记录", "waveform", .purple); case .favorites: ("我喜欢的音乐", "heart.fill", .pink); case .offline: ("离线音乐", "arrow.down.circle.fill", .teal)
		case .exchange: ("名片交换", "person.2.wave.2.fill", .indigo); case .exchangeHistory: ("交换记录", "rectangle.stack.person.crop.fill", .indigo); case .cardStyle: ("卡面更替", "paintpalette.fill", .purple)
		case .residence: ("居住地址", "location.fill", .blue); case .message: ("留言", "text.bubble.fill", .blue)
		}
	}
	var title: LocalizedStringKey { meta.title }; var symbol: String { meta.symbol }; var tint: Color { meta.tint }
}
private struct MineWidgetEditor: View {
	@Environment(\.dismiss) private var dismiss; @Binding var layout: String
	var body: some View {
		let widgets = MineWidget.decode(layout), shown = Set(widgets), available = MineWidget.allCases.filter { !shown.contains($0) }
		NavigationStack {
			List {
				Section("已显示") {
					ForEach(widgets) { Label($0.title, systemImage: $0.symbol) }
						.onMove { var l = widgets; l.move(fromOffsets: $0, toOffset: $1); layout = MineWidget.encode(l) }
						.onDelete { var l = widgets; l.remove(atOffsets: $0); layout = MineWidget.encode(l) }
				}
				if !available.isEmpty {
					Section("可添加") { ForEach(available) { w in Button { layout = MineWidget.encode(widgets + [w]) } label: { HStack { Label(w.title, systemImage: w.symbol).foregroundStyle(.primary); Spacer(); Image(systemName: "plus.circle.fill").foregroundStyle(.green) } }.accessibilityHint("添加小组件") } }
				}
			}.environment(\.editMode, .constant(.active)).navigationTitle("编辑小组件").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
		}.presentationDragIndicator(.visible)
	}
}
