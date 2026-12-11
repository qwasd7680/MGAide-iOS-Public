import SwiftUI
import SwiftData
import AlertKit
import SDWebImageSwiftUI

struct SettingView: View {
	@Environment(\.modelContext) private var modelContext
	@Query(sort: \UserInfoEntity.updatedAt, order: .reverse) private var cachedUsers: [UserInfoEntity]
	@State private var cacheDescription: LocalizedStringKey = "正在计算…"; @State private var isClearingCache = false
	@State private var showClearCacheConfirmation = false; @State private var showClearCacheResult = false; @State private var clearCacheResult: LocalizedStringKey = ""
	private var userInfo: UserInfoEntity? { cachedUsers.first }

	var body: some View {
		List {
			Section { NavigationLink { if userInfo == nil { LoginView() } else { SettingsAccountView() } } label: { SettingsAccountRow(userInfo: userInfo) } }
			Section("功能") { navRow("music.note", .pink, "音频") { SettingsAudioView() } }
			Section("通用") {
				navRow("paintpalette.fill", .purple, "主题") { SettingsThemeView() }; navRow("globe", .blue, "语言") { SettingsLanguageView() }; navRow("square.grid.2x2", .indigo, "小组件") { SettingsMusicWidgetsView() }
				navRow("server.rack", .teal, "内容源 Base URL") { SettingsContentSourceView() }
					.accessibilityIdentifier("settings.contentSource")
				Button { showClearCacheConfirmation = true } label: { HStack { SettingsRow(icon: "trash.fill", iconColor: .orange, title: "清除缓存", subtitle: cacheDescription); Spacer(); if isClearingCache { ProgressView() } }.contentShape(Rectangle()) }.buttonStyle(.plain).disabled(isClearingCache)
			}
			Section("支持") {
				navRow("exclamationmark.bubble.fill", .blue, "问题反馈", "邮件反馈与导出诊断日志") { FeedbackView() }
				navRow("arrow.triangle.2.circlepath.circle.fill", .teal, "更新", "当前版本 v\(AppBuildRelease.current.displayVersion)") { SettingsUpdateView() }.accessibilityIdentifier("settings.update")
				navRow("lock.shield.fill", .indigo, "权限") { SettingsPermissionsView() }
			}
			Section("关于") {
				navRow("person.3.fill", .yellow, "制作人员") { CreditsView() }; navRow("doc.text.fill", .gray, "软件使用条款") { TermsOfServiceView() }; navRow("hand.raised.fill", .gray, "隐私协议") { PrivacyPolicyView() }
				navRow("chevron.left.forwardslash.chevron.right", .brown, "开放源代码许可") { OpenSourceLicensesView() }
			}
		}.themedPageBackground().navigationTitle("设置").navigationBarTitleDisplayMode(.inline).task { await refreshCacheSize() }
		.confirmationDialog("清除缓存？", isPresented: $showClearCacheConfirmation, titleVisibility: .visible) { Button("清除缓存", role: .destructive) { clearCache() }; Button("取消", role: .cancel) {} } message: { Text("将清除图片、网络和歌词的临时文件。播放缓存和已下载的歌曲可在「离线音乐」中管理。") }
		.alert("缓存清理", isPresented: $showClearCacheResult) { Button("好", role: .cancel) {} } message: { Text(clearCacheResult) }
	}
	private func navRow<D: View>(_ icon: String, _ color: Color, _ title: LocalizedStringKey, _ subtitle: LocalizedStringKey? = nil, @ViewBuilder dest: () -> D) -> some View {
		NavigationLink(destination: dest) { SettingsRow(icon: icon, iconColor: color, title: title, subtitle: subtitle) }
	}
	@MainActor private func refreshCacheSize() async {
		guard !isClearingCache else { return }
		cacheDescription = "可清理：\(AppCacheManager.formattedSize(await Task.detached(priority: .utility) { AppCacheManager.diskCacheSize() }.value))"
	}
	private func clearCache() {
		guard !isClearingCache else { return }; isClearingCache = true; cacheDescription = "正在清理…"
		Task { @MainActor in
			let before = await Task.detached(priority: .utility) { AppCacheManager.diskCacheSize() }.value
			await LyricsService.shared.clearCache(); URLCache.shared.removeAllCachedResponses(); SDImageCache.shared.clearMemory()
			await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in SDImageCache.shared.clearDisk { c.resume() } }
			await Task.detached(priority: .utility) { AppCacheManager.clearDiskCaches() }.value
			let remaining = await Task.detached(priority: .utility) { AppCacheManager.diskCacheSize() }.value, cleared = max(before - remaining, 0)
			cacheDescription = "可清理：\(AppCacheManager.formattedSize(remaining))"
			clearCacheResult = cleared > 0 ? "已清理 \(AppCacheManager.formattedSize(cleared)) 缓存。" : "缓存已清理。"
			isClearingCache = false; showClearCacheResult = true
		}
	}
}

struct SettingsContentSourceView: View {
	@Environment(\.dismiss) private var dismiss
	@AppStorage(ContentEndpoints.preferenceKey) private var savedAddress = ""
	@State private var address = ""

	private var validatedURL: URL? { ContentEndpoints.validatedURL(address) }

	var body: some View {
		Form {
			Section {
				TextField("Base URL", text: $address, prompt: Text(verbatim: "https://example.com/uploads/"))
					.keyboardType(.URL)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
					.submitLabel(.done)
					.onSubmit(save)
					.accessibilityIdentifier("settings.contentSource.address")
			} footer: {
				if !address.isEmpty && validatedURL == nil {
					Text("请输入完整的 HTTPS 地址，地址中不能包含账号、密码、查询参数或片段。")
				} else {
					Text("填写音乐、图库等内容目录的 HTTPS 地址。")
				}
			}
			Section {
				Button("保存", action: save)
					.disabled(validatedURL == nil || validatedURL?.absoluteString == savedAddress)
					.accessibilityIdentifier("settings.contentSource.save")
				if !savedAddress.isEmpty {
					Button("清除自定义地址", role: .destructive) {
						savedAddress = ""
						dismiss()
					}
				}
			}
			if savedAddress.isEmpty && ContentEndpoints.current == nil {
				Section { Label("尚未配置内容源", systemImage: "info.circle") }
			}
		}
		.themedPageBackground()
		.navigationTitle("内容源 Base URL")
		.navigationBarTitleDisplayMode(.inline)
		.onAppear { address = ContentEndpoints.current?.baseURL.absoluteString ?? "" }
	}

	private func save() {
		guard let validatedURL else { return }
		savedAddress = validatedURL.absoluteString
		dismiss()
	}
}

private enum AppCacheManager {
	private static let fileSizeKeys: Set<URLResourceKey> = [.isRegularFileKey, .fileAllocatedSizeKey, .totalFileAllocatedSizeKey]
	private static var songCachePath: String { SongPlaybackCache.root.resolvingSymlinksInPath().standardizedFileURL.path }
	private static var cacheDirectories: [URL] { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask) + [FileManager.default.temporaryDirectory] }
	static func diskCacheSize() -> Int64 { cacheDirectories.reduce(0) { $0 + allocatedSize(of: $1) } }
	static func clearDiskCaches() {
		let fm = FileManager.default, excluded = songCachePath
		for dir in cacheDirectories { for item in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where item.resolvingSymlinksInPath().standardizedFileURL.path != excluded { try? fm.removeItem(at: item) } }
	}
	static func formattedSize(_ bytes: Int64) -> String {
		guard bytes > 0 else { return "0 KB" }
		let f = ByteCountFormatter(); f.countStyle = .file; f.allowedUnits = [.useKB, .useMB, .useGB]; f.includesUnit = true; f.isAdaptive = true; return f.string(fromByteCount: bytes)
	}
	private static func allocatedSize(of directory: URL) -> Int64 {
		guard let e = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(fileSizeKeys), options: [.skipsPackageDescendants], errorHandler: { _, _ in true }) else { return 0 }
		var total: Int64 = 0, excluded = songCachePath
		for case let url as URL in e {
			if url.resolvingSymlinksInPath().standardizedFileURL.path == excluded { e.skipDescendants(); continue }
			if let v = try? url.resourceValues(forKeys: fileSizeKeys), v.isRegularFile == true { total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0) }
		}
		return total
	}
}
private struct SettingsAccountRow: View {
	let userInfo: UserInfoEntity?
	var body: some View {
		HStack(spacing: 12) {
			Group { if let a = userInfo?.avatar, let u = URL(string: a) { AsyncImage(url: u) { $0.resizable().scaledToFill() } placeholder: { placeholder } } else { placeholder } }.frame(width: 40, height: 40).clipShape(Circle())
			VStack(alignment: .leading, spacing: 2) { Text(userInfo?.nickname ?? "账户管理").font(.headline); (userInfo.map { Text("UID \($0.uid)") } ?? Text("登录账号")).font(.caption).foregroundStyle(.secondary) }
		}.padding(.vertical, 4)
	}
	private var placeholder: some View { Image(systemName: "person.crop.circle.fill").resizable().scaledToFit().foregroundStyle(.secondary) }
}
private struct SettingsMusicWidgetsView: View {
	@AppStorage(MusicWidgetSnapshot.visibilityKey) private var showPlayback = true
	var body: some View { Form { Section { Label("播放器", systemImage: "music.note"); Label("歌词", systemImage: "quote.bubble"); Label("快捷入口", systemImage: "square.grid.2x2") } footer: { Text("长按 iOS 主屏幕，选择添加小组件，再搜索毛怪助手。") }; Toggle("在小组件显示当前曲目和歌词", isOn: $showPlayback) }.themedPageBackground().navigationTitle("小组件").navigationBarTitleDisplayMode(.inline) }
}
private struct SettingsLanguageView: View {
	@AppStorage(AppLanguage.preferenceKey) private var language: AppLanguage = .system
	var body: some View { Form { Picker("应用语言", selection: $language) { Text("跟随系统").tag(AppLanguage.system); Text(verbatim: "简体中文").tag(AppLanguage.simplifiedChinese); Text(verbatim: "廣東話").tag(AppLanguage.cantonese); Text(verbatim: "日本語").tag(AppLanguage.japanese); Text(verbatim: "English").tag(AppLanguage.english) }.pickerStyle(.inline) }.themedPageBackground().navigationTitle("语言").navigationBarTitleDisplayMode(.inline) }
}
struct SettingsRow: View {
	let icon: String; let iconColor: Color; let title: LocalizedStringKey; var subtitle: LocalizedStringKey? = nil
	var body: some View {
		HStack(spacing: 12) {
			Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).frame(width: 28, height: 28).background(iconColor).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
			VStack(alignment: .leading, spacing: 2) { Text(title).font(.body).foregroundStyle(.primary); if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) } }
		}.padding(.vertical, 2)
	}
}
