import SwiftUI
import UIKit

struct QqGroupItem: Decodable, Identifiable {
	let name, category, groupLink, avatarLink, description: String?
	let pinOrder, shelfOrder: Int?
	let tags: [String]?

	enum CodingKeys: String, CodingKey {
		case name = "群名", category = "分类", groupLink = "群链接", avatarLink = "群头像图片链接"
		case pinOrder = "置顶序号", shelfOrder = "上架序号", description = "群简介", tags = "tag"
	}

	var id: String { displayName + "|" + (joinLink ?? "") }
	var displayName: String { name?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? "未命名群聊" }
	var displayCategory: String { category?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
	var displayDescription: String { description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
	var joinLink: String? { groupLink?.replacingOccurrences(of: "`", with: "").trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty }
	var avatarURL: URL? {
		for text in [groupLink, description, avatarLink] {
			guard let text, let range = text.range(of: #"\b[0-9]{5,12}\b"#, options: .regularExpression) else { continue }
			let num = String(text[range])
			return URL(string: "https://p.qlogo.cn/gh/\(num)/\(num)/100")
		}
		return nil
	}

	func matches(_ query: String) -> Bool {
		([displayName, displayDescription, joinLink ?? ""] + (tags ?? [])).contains { $0.localizedCaseInsensitiveContains(query) }
	}
}

private extension String { var nonEmpty: String? { isEmpty || lowercased() == "null" ? nil : self } }

struct GroupRecView: View {
	@EnvironmentObject private var appModel: AppModel
	@StateObject private var viewModel = AsyncResourceViewModel<QqGroupItem>()
	@State private var category = "常规"
	@State private var query = ""

	private var displayedGroups: [QqGroupItem] {
		viewModel.items.filter { $0.displayCategory == category && (query.isEmpty || $0.matches(query)) }.sorted { a, b in
			if a.pinOrder != nil || b.pinOrder != nil { return (a.pinOrder ?? .max) < (b.pinOrder ?? .max) }
			if a.shelfOrder != b.shelfOrder { return (a.shelfOrder ?? .min) > (b.shelfOrder ?? .min) }
			return a.displayName.compare(b.displayName, locale: Locale(identifier: "zh_CN")) == .orderedAscending
		}
	}

	var body: some View {
		VStack(spacing: 0) {
			Picker("分类", selection: $category) { Text("常规").tag("常规"); Text("城市").tag("城市") }
				.pickerStyle(.segmented).padding(.horizontal, 20).padding(.vertical, 10)
			AsyncResourceContainer(
				isLoading: viewModel.isLoading, isEmpty: viewModel.items.isEmpty, errorMessage: viewModel.errorMessage,
				loadingTitle: "加载中…", errorTitle: "加载失败",
				onRetry: { Task { await viewModel.load(force: true) { try await appModel.apiClient.fetchQqGroups() } } }
			) {
				if displayedGroups.isEmpty { ContentUnavailableView("暂无群聊", systemImage: "person.3") } else {
					ScrollView { LazyVStack(spacing: 10) { ForEach(displayedGroups) { QqGroupRow(item: $0) } }.padding(20) }
				}
			}
		}
		.themedPageBackground().navigationTitle("群聊推荐").navigationBarTitleDisplayMode(.inline)
		.searchable(text: $query, prompt: "搜索QQ群名称或号码")
		.task { await viewModel.load { try await appModel.apiClient.fetchQqGroups() } }
	}
}

private struct QqGroupRow: View {
	let item: QqGroupItem
	var webLinkAction: ((URL) -> Void)? = nil
	@Environment(\.openURL) private var openURL
	@State private var copiedGroupNumber = false

	var body: some View {
		Button(action: join) {
			HStack(alignment: .top, spacing: 12) {
				AsyncImage(url: item.avatarURL) { $0.resizable().scaledToFill() } placeholder: {
					Text(String(item.displayName.prefix(1))).font(.headline)
						.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.cyan.opacity(0.12))
				}.frame(width: 48, height: 48).clipShape(Circle())
				VStack(alignment: .leading, spacing: 4) {
					Text(item.displayName).font(.headline).foregroundStyle(.primary)
					if !item.displayDescription.isEmpty { Text(item.displayDescription).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
				}
				Spacer(minLength: 4)
				if item.joinLink != nil { Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 12) }
			}.padding(16).frame(maxWidth: .infinity, alignment: .leading)
			.background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
		}.buttonStyle(.plain).disabled(item.joinLink == nil)
		.alert("已复制群号", isPresented: $copiedGroupNumber) { Button("好", role: .cancel) {} } message: { Text("未检测到 QQ，可在 QQ 中搜索群号加入。") }
	}

	private func join() {
		guard let link = item.joinLink else { return }
		if link.allSatisfy(\.isNumber) {
			let scheme = "mqqapi://card/show_pslcard?src_type=internal&version=1&uin=\(link)&card_type=group&source=qrcode"
			if let url = URL(string: scheme), UIApplication.shared.canOpenURL(url) { openURL(url) }
			else { UIPasteboard.general.string = link; copiedGroupNumber = true }
		} else if let url = URL(string: link) {
			if let webLinkAction, url.scheme == "https" || url.scheme == "http" { webLinkAction(url) } else { openURL(url) }
		}
	}
}

struct ClubView: View {
	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 16) {
				Image("MaoGuaiClub").resizable().scaledToFit().frame(maxWidth: .infinity).frame(height: 220)
				InfoCard(title: "关于毛怪俱乐部") {
					InfoLine(title: "简介", value: "由Hanser直播弹幕组组织，是一群喜欢听憨唱歌的毛怪。主业看直播，兼职刷弹幕，摸鱼做网站(现在还有App了)，偶尔发视频。")
					InfoLine(title: "文字转播组", value: "文字转播组，全名毛怪文字转播无障碍志愿服务组织，于2021年元旦正式挂牌成立，是一群立足以文字记录下直播内容的乐于奉献的毛怪群体。该组的前身为记录组，历经一年的架构重组和内容结构重构而成，文字转播组致力于尽可能还原直播时的内容，方便来不及看直播的各位毛怪们能快速地浏览完整场直播的精彩片段，方便切片创作者根据内容定位时间。转播内容主要在毛怪俱乐部 App 和网站的直播记录，以及每次直播结束后 Hanser直播高能精剪的动态下更新。\n\n——我可能是个假极客")
					InfoLine(title: "建议", value: "可以去 B 站关注他们。漫展、演唱会、专辑等消息，他们都掌握着第一手资讯，也会整理每周、每月的动态。想及时了解憨的消息，关注他们准没错。")
					InfoLine(title: "区分", value: "毛怪助手并非官方产物；毛怪俱乐部由弹幕组建立，毛怪助手由民间毛怪独立制作，两者没有任何联系，请不要搞混。也请少在官方的群、频道、毛吧里讨论毛怪助手。")
				}
				Link(destination: URL(string: "https://2550505.com/")!) { ToolActionRow(title: "前往 2550505.com 查看更多") }.buttonStyle(.plain)
			}.padding(20)
		}.themedPageBackground().navigationTitle("毛怪俱乐部").navigationBarTitleDisplayMode(.inline)
	}
}
