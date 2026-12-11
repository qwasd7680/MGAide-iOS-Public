import SwiftUI
import SDWebImageSwiftUI

@MainActor final class HanserDynamicViewModel: ObservableObject {
	@Published private(set) var posts: [HanserDynamicPost] = []; @Published private(set) var failedSources: Set<HanserDynamicSource> = []
	@Published private(set) var isLoading = false; @Published private(set) var hasLoaded = false
	private let service: HanserDynamicServiceProtocol; private var refreshTask: Task<Void, Never>?
	init(service: HanserDynamicServiceProtocol) { self.service = service }
	func refresh() async {
		if let existing = refreshTask { await existing.value; return }
		let task = Task { [weak self] in guard let self else { return }; defer { self.refreshTask = nil }; await self.performRefresh() }
		refreshTask = task; await task.value
	}
	private func performRefresh() async {
		isLoading = true; defer { isLoading = false }
		await withTaskGroup(of: (HanserDynamicSource, [HanserDynamicPost]?).self) { group in
			for source in HanserDynamicSource.allCases { group.addTask { [service] in (source, try? await service.posts(from: source)) } }
			for await (source, result) in group {
				guard !Task.isCancelled else { continue }
				if let result {
					failedSources.remove(source)
					posts = (posts.filter { $0.source != source } + result).sorted { let l = $0.date ?? .distantPast, r = $1.date ?? .distantPast; return l == r ? $0.id < $1.id : l > r }
				} else { failedSources.insert(source) }
			}
		}
		if !Task.isCancelled { hasLoaded = true }
	}
}

struct HanserDynamicView: View {
	@StateObject private var model: HanserDynamicViewModel
	@Environment(\.dynamicTypeSize) private var typeSize; @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
	@State private var width: CGFloat = 390
	init(service: HanserDynamicServiceProtocol) { _model = StateObject(wrappedValue: HanserDynamicViewModel(service: service)) }
	private var columns: Int { (typeSize.isAccessibilitySize || voiceOver || width < 320) ? 1 : (width >= 960 ? 3 : 2) }
	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 14) {
				if model.posts.isEmpty {
					if !model.hasLoaded || model.isLoading { ProgressView("正在加载动态…").frame(maxWidth: .infinity, minHeight: 180) }
					else { ContentUnavailableView { Label(model.failedSources.isEmpty ? "暂无动态" : "动态暂时无法加载", systemImage: model.failedSources.isEmpty ? "text.bubble" : "wifi.exclamationmark") } actions: { Button("重试") { Task { await model.refresh() } } } }
				}
				ForEach(HanserDynamicSource.allCases.filter(model.failedSources.contains)) { source in
					HStack(spacing: 8) {
						Image(systemName: "exclamationmark.circle").accessibilityHidden(true); Text("未能刷新\(Text(LocalizedStringKey(source.name)))动态"); Spacer(); Link("查看主页", destination: source.profileURL)
					}.font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.vertical, 10).background(.background, in: RoundedRectangle(cornerRadius: 12))
				}
				HStack(alignment: .top, spacing: 12) {
					ForEach(0..<columns, id: \.self) { col in
						LazyVStack(spacing: 12) {
							ForEach(stride(from: col, to: model.posts.count, by: columns).map { model.posts[$0] }) { post in
								NavigationLink { DynamicPostDetail(post: post) } label: { DynamicPostCard(post: post) }
									.buttonStyle(.plain).accessibilityIdentifier("dynamic.post." + post.id).contextMenu { Link("查看原文", destination: post.originalURL); ShareLink(item: post.originalURL) }
							}
						}
					}
				}
			}.padding(.horizontal, 16).padding(.vertical, 10).readableContent(maxWidth: 1320)
		}.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if $0 > 0 { width = $0 } }
		.background(Color(uiColor: .systemGroupedBackground)).navigationTitle("动态")
		.toolbar {
			Menu {
				Button("刷新", systemImage: "arrow.clockwise") { Task { await model.refresh() } }.disabled(model.isLoading)
				ForEach(HanserDynamicSource.allCases) { Link(LocalizedStringKey($0.name), destination: $0.profileURL) }
			} label: { Label("动态来源", systemImage: "ellipsis.circle") }.accessibilityIdentifier("dynamic.sources")
		}
		.refreshable { await model.refresh() }.onAppear { guard !model.hasLoaded, !model.isLoading else { return }; Task { await model.refresh() } }
	}
}

private struct DynamicPostCard: View {
	let post: HanserDynamicPost; @State private var imageRatio: CGFloat = 1
	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			if let cover = post.images.first {
				Rectangle().fill(.quaternary).aspectRatio(imageRatio, contentMode: .fit)
					.overlay { WebImage(url: cover).resizable().onSuccess { img, _, _ in if img.size.height > 0 { imageRatio = min(2, max(0.8, img.size.width / img.size.height)) } }.scaledToFill() }
					.overlay(alignment: .bottomTrailing) { if post.images.count > 1 { Label(post.images.count.formatted(), systemImage: "photo.on.rectangle").font(.caption2.bold()).foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 4).background(.black.opacity(0.55), in: Capsule()).padding(6) } }.clipped().accessibilityHidden(true)
			}
			VStack(alignment: .leading, spacing: 8) {
				if !post.title.isEmpty { Text(verbatim: post.title).font(.headline).lineLimit(2) }
				if !post.body.isEmpty, post.title != post.body { Text(verbatim: post.body).font(post.title.isEmpty ? .headline : .subheadline).foregroundStyle(post.title.isEmpty ? Color.primary : .secondary).lineLimit(4) }
				if !post.quotedBody.isEmpty { Text(verbatim: post.quotedBody).font(.caption).foregroundStyle(.secondary).lineLimit(2).padding(6).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary, in: RoundedRectangle(cornerRadius: 6)) }
				Label(LocalizedStringKey(post.source.name), systemImage: post.source == .bilibili ? "play.tv" : "person.2").font(.caption.weight(.medium)).foregroundStyle(.secondary)
				HStack { if let date = post.date { Text(date, format: .dateTime.month().day()) }; Spacer(minLength: 4); if let likes = post.likes, likes >= 0 { Label(likes.formatted(), systemImage: "heart") } }.font(.caption2).foregroundStyle(.secondary)
			}.padding(12)
		}.frame(maxWidth: .infinity, alignment: .leading).background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16)).clipShape(RoundedRectangle(cornerRadius: 16)).contentShape(Rectangle())
		.onChange(of: post.images.first) { _, _ in imageRatio = 1 }
	}
}

private struct DynamicPostDetail: View {
	let post: HanserDynamicPost; @State private var selectedImages: AlbumImageCollection?
	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 18) {
				HStack {
					Circle().fill(.quaternary).frame(width: 40, height: 40).overlay { if let avatar = post.avatar { WebImage(url: avatar).resizable().scaledToFill() } }.clipShape(Circle()).accessibilityHidden(true)
					VStack(alignment: .leading, spacing: 2) {
						Text(verbatim: post.author).font(.headline)
						HStack { Text(LocalizedStringKey(post.source.name)); if let date = post.date { Text(date, format: .dateTime.year().month().day().hour().minute()) } }.font(.caption).foregroundStyle(.secondary)
					}
				}
				if !post.title.isEmpty { Text(verbatim: post.title).font(.title2.bold()) }
				if !post.body.isEmpty, post.body != post.title { Text(verbatim: post.body).textSelection(.enabled) }
				if !post.quotedBody.isEmpty { Text(verbatim: post.quotedBody).textSelection(.enabled).padding().frame(maxWidth: .infinity, alignment: .leading).background(.quaternary, in: RoundedRectangle(cornerRadius: 12)) }
				if !post.images.isEmpty {
					LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 8)], spacing: 8) {
						ForEach(post.images.indices, id: \.self) { i in
							Button { selectedImages = AlbumImageCollection(title: post.title, images: post.images.map { AlbumAsset(title: "", url: $0.absoluteString) }, initialIndex: i) } label: {
								Color(uiColor: .secondarySystemFill).aspectRatio(1, contentMode: .fit).overlay { WebImage(url: post.images[i]).resizable().scaledToFill() }.clipShape(RoundedRectangle(cornerRadius: 12))
							}.buttonStyle(.plain).accessibilityLabel("查看第 \(i + 1) 张配图")
						}
					}
				}
				HStack(spacing: 18) { if let likes = post.likes, likes >= 0 { Label(likes.formatted(), systemImage: "heart") }; if let replies = post.replies, replies >= 0 { Label(replies.formatted(), systemImage: "bubble.right") } }.font(.subheadline).foregroundStyle(.secondary)
				Link(destination: post.originalURL) { Label("查看原文", systemImage: "safari") }.buttonStyle(.bordered).accessibilityIdentifier("dynamic.original")
			}.frame(maxWidth: .infinity, alignment: .leading).padding(20).readableContent(maxWidth: 820)
		}.navigationTitle("动态详情").navigationBarTitleDisplayMode(.inline).toolbar { ShareLink(item: post.originalURL) }.fullScreenCover(item: $selectedImages) { AlbumImageViewer(collection: $0) }
	}
}
