import SwiftUI

struct SettingsUpdateView: View {
	@EnvironmentObject private var appModel: AppModel
	@StateObject private var viewModel = AppUpdateViewModel()
	@State private var checkRequested = false

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 14) {
				statusCard
				if case .available(let release) = viewModel.state {
					VStack(alignment: .leading, spacing: 16) {
						Text("新版本 \(release.version)").font(.title3.weight(.bold))
						if !release.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { ReleaseNotesView(markdown: release.notes) }
						Link("查看版本详情", destination: release.url)
					}.updateCard()
				}
				bundledChangelogCard
			}
			.padding(.horizontal, 20).padding(.vertical, 16).frame(maxWidth: 680).frame(maxWidth: .infinity)
		}
		.themedPageBackground().navigationTitle("更新").navigationBarTitleDisplayMode(.inline)
		.onAppear { if viewModel.state == .idle { checkRequested = true } }
		.task(id: checkRequested) {
			guard checkRequested else { return }
			await viewModel.check(using: appModel.updateService, currentVersion: appVersion); checkRequested = false
		}
	}

	private var statusCard: some View {
		let meta = statusMeta
		return VStack(alignment: .leading, spacing: 16) {
			HStack(alignment: .top, spacing: 14) {
				VStack(alignment: .leading, spacing: 6) {
					Label(meta.title, systemImage: meta.symbol).font(.headline).foregroundStyle(meta.color)
					Text("MG Aide \(displayVersion)").font(.subheadline).foregroundStyle(.secondary)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				if case .available(let release) = viewModel.state {
					Link(destination: release.downloadURL ?? release.url) {
						Image(systemName: "arrow.down").font(.title3.weight(.semibold))
							.frame(width: 48, height: 48).background(Color.accentColor, in: Circle()).foregroundStyle(.white)
					}
					.accessibilityLabel(release.downloadURL == nil ? "查看新版本" : "下载新版本 IPA")
				}
			}
			Text("当前版本 \(appVersion)（\(appBuild)）").font(.caption).foregroundStyle(.secondary)
				.frame(maxWidth: .infinity, minHeight: 30, alignment: .leading).contentShape(Rectangle())
				.accessibilityIdentifier("settings.currentVersion")
			if case .failed(let message) = viewModel.state { Text(message).font(.subheadline).foregroundStyle(.secondary) }
			else if case .available = viewModel.state { Text("下载 IPA 后需自行签名安装。").font(.caption).foregroundStyle(.secondary) }
			Button { checkRequested = true } label: {
				HStack(spacing: 8) { if viewModel.isChecking { ProgressView() }; Text(viewModel.isChecking ? "正在检查…" : "检查更新").fontWeight(.semibold) }
					.frame(maxWidth: .infinity, minHeight: 44)
			}
			.buttonStyle(.bordered).disabled(viewModel.isChecking || checkRequested).accessibilityIdentifier("updates.check")
		}
		.updateCard()
	}

	private var bundledChangelogCard: some View {
		let ver = Text(BundledAppChangelog.version).font(.title.weight(.bold))
		let date = Text(BundledAppChangelog.date).font(.subheadline).foregroundStyle(.secondary)
		return VStack(alignment: .leading, spacing: 18) {
			VStack(alignment: .leading, spacing: 8) {
				Text("本次更新").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
				ViewThatFits(in: .horizontal) {
					HStack(alignment: .firstTextBaseline, spacing: 12) { ver; date }
					VStack(alignment: .leading, spacing: 4) { ver; date }
				}
			}
			ForEach(Array(BundledAppChangelog.changes.enumerated()), id: \.offset) { _, change in
				let color: Color = change.added ? .blue : .green
				HStack(alignment: .top, spacing: 10) {
					Text(change.added ? "新增" : "优化").font(.caption.weight(.medium)).foregroundStyle(color)
						.padding(.horizontal, 8).padding(.vertical, 3)
						.background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 6)).fixedSize()
					Text(change.content).font(.subheadline).foregroundStyle(.secondary).lineSpacing(4).frame(maxWidth: .infinity, alignment: .leading)
				}
				.accessibilityElement(children: .combine)
			}
			Link(destination: GitHubAppUpdateService.releasesURL) {
				Text("查看所有更新日志").font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 52)
					.background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
			}
			.buttonStyle(.plain)
		}
		.updateCard().accessibilityIdentifier("updates.bundledChangelog")
	}

	private var appVersion: String { AppBuildRelease.current.displayVersion }
	private var appBuild: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "–" }
	private var displayVersion: String {
		if case .available(let r) = viewModel.state { return r.version.hasPrefix("v") ? String(r.version.dropFirst()) : r.version }
		return appVersion
	}
	private var statusMeta: (title: String, symbol: String, color: Color) {
		switch viewModel.state {
		case .idle: ("检查新版本", "arrow.triangle.2.circlepath", .primary)
		case .checking: ("正在检查更新", "arrow.triangle.2.circlepath", .primary)
		case .upToDate: ("已是最新版本", "checkmark.circle.fill", .primary)
		case .available: ("有新版本", "arrow.up.circle.fill", .accentColor)
		case .failed: ("检查更新失败", "exclamationmark.circle", .orange)
		}
	}
}

private enum BundledAppChangelog {
	static let version = "8.6.0-beta", date = "2026.12.01"
	static let changes: [(added: Bool, content: LocalizedStringKey)] = [
		(false, "音频首页支持自定义板块和上新来源，点歌词选段可从该句开始播放。"),
		(true, "新增掌上歌词与离线音乐管理，收藏支持搜索、置顶和批量整理。"),
		(false, "优化横屏播放器和按钮点击区域，修复播放时更多菜单闪烁。"),
		(true, "动态按时间汇总 Hanser 的哔哩哔哩和毛怪俱乐部帖子，支持查看配图和分享原文。"),
		(false, "我的页面支持自选小组件。工具新增手持弹幕和充电音效，并修复图库顶部遮挡。")
	]
}

private extension View {
	func updateCard() -> some View { padding(18).frame(maxWidth: .infinity, alignment: .leading).background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20)) }
}
