import SwiftUI
import WidgetKit

struct AppBuildRelease {
	static let current = AppBuildRelease(
		version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0",
		channel: Bundle.main.object(forInfoDictionaryKey: "MGAideReleaseChannel") as? String
	)
	let version: String
	let channel: String?
	var isBeta: Bool { channel == "beta" }
	var displayVersion: String { isBeta ? version + "-beta" : version }
	private var acknowledgementKey: String { "mgaide.acknowledgedBeta." + displayVersion }
	func needsNotice(in defaults: UserDefaults = .standard) -> Bool { isBeta && !defaults.bool(forKey: acknowledgementKey) }
	func acknowledge(in defaults: UserDefaults = .standard) { if isBeta { defaults.set(true, forKey: acknowledgementKey) } }
}

struct AppRootView: View {
	@EnvironmentObject private var appModel: AppModel
	@Environment(\.openURL) private var openURL
	@AppStorage("mgaide.themeMode") private var themeModeRawValue = "follow_system"
	@AppStorage(AppLanguage.preferenceKey) private var language: AppLanguage = .system
	@State private var shortcut: Shortcut?
	@State private var musicWidgetRoute: MusicWidgetRoute?
	@State private var showBetaNotice = false
	@State private var deferredURL: URL?

	private enum Shortcut: String, Identifiable { case liveMonitor; var id: Self { self } }
	private var colorSchemeBinding: ColorScheme? {
		switch AppSettings.ThemeMode(rawValue: themeModeRawValue) { case .light: .light; case .dark: .dark; default: nil }
	}

	var body: some View {
		MainTabView(musicWidgetRoute: $musicWidgetRoute)
			.environmentObject(appModel.homePlayer).preferredColorScheme(colorSchemeBinding)
			.sheet(item: $shortcut) { _ in
				NavigationStack {
					LiveMonitorView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { shortcut = nil } } }
				}
			}
			.onAppear { showBetaNotice = AppBuildRelease.current.needsNotice() }
			.alert("MGAide \(AppBuildRelease.current.version) Beta", isPresented: $showBetaNotice) {
				Button("我知道了") { AppBuildRelease.current.acknowledge() }
			} message: { Text("这是测试版，部分功能可能不稳定。遇到问题，可前往「我的」→「设置」→「问题反馈」告诉我们。") }
			.onOpenURL { url in
				if AppBuildRelease.current.needsNotice() { deferredURL = url; showBetaNotice = true } else { openShortcut(url) }
			}
			.onChange(of: showBetaNotice) { _, visible in if !visible, let url = deferredURL { deferredURL = nil; openShortcut(url) } }
			.environment(\.locale, language.locale)
			.onChange(of: language, initial: true) { _, lang in
				if lang.shareWithWidgets(in: LiveMonitorConstants.appGroupIdentifier) { WidgetCenter.shared.reloadAllTimelines() }
			}
	}

	private func openShortcut(_ url: URL) {
		guard url.scheme?.lowercased() == "mgaide", let host = url.host?.lowercased() else { return }
		if let route = MusicWidgetRoute(rawValue: host) { shortcut = nil; musicWidgetRoute = route; return }
		guard host == "live-monitor" else { return }
		let roomID = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "room_id" }?.value
		if let roomID, let id = UInt64(roomID), id > 0, let liveURL = URL(string: "https://live.bilibili.com/\(id)") { openURL(liveURL) }
		else { shortcut = .liveMonitor }
	}
}

#Preview { AppRootView().environmentObject(AppModel()) }
