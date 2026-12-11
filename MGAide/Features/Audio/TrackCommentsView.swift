import SwiftUI

struct TrackCommentsView: View {
	let song: MusicItem
	@EnvironmentObject private var appModel: AppModel
	@Environment(\.dismiss) private var dismiss
	@State private var selectedSource: TrackCommentSource?
	@State private var offset = 0
	@State private var revision = 0
	@State private var comments: [TrackComment] = []
	@State private var nextOffset: Int?
	@State private var isLoading = true
	@State private var hasError = false

	private struct Request: Equatable { let songKey: String; let source: TrackCommentSource?; let offset, revision: Int }
	private func resolvedSource(in sources: [TrackCommentSource]) -> TrackCommentSource? { selectedSource.flatMap { sources.contains($0) ? $0 : nil } ?? sources.first }
	private func currentRequest(for source: TrackCommentSource?) -> Request { Request(songKey: song.playbackKey, source: source, offset: offset, revision: revision) }

	var body: some View {
		let sources = TrackCommentSource.sources(for: song)
		let activeSource = resolvedSource(in: sources)
		let req = currentRequest(for: activeSource)
		NavigationStack {
			VStack(spacing: 0) {
				if sources.count > 1 {
					Picker("评论平台", selection: Binding(get: { activeSource }, set: { select($0, current: activeSource) })) {
						ForEach(sources) { Text(LocalizedStringKey($0.title)).tag(Optional($0)) }
					}.pickerStyle(.segmented).padding()
				}
				content(for: activeSource)
			}
			.themedPageBackground().navigationTitle("歌曲评论").navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
				if let activeSource {
					ToolbarItem(placement: .primaryAction) { Link(destination: activeSource.publicURL) { Label("在平台打开", systemImage: "arrow.up.right.square") } }
				}
			}
		}
		.onChange(of: song.playbackKey) { _, _ in selectedSource = nil; resetPaging() }
		.task(id: req) { [req] in await load(req) }
	}

	@ViewBuilder private func content(for source: TrackCommentSource?) -> some View {
		if source == nil { ContentUnavailableView("暂无评论来源", systemImage: "bubble.left") }
		else if comments.isEmpty, isLoading { ProgressView("正在加载…").frame(maxHeight: .infinity) }
		else if comments.isEmpty, hasError {
			ContentUnavailableView { Label("评论加载失败", systemImage: "wifi.exclamationmark") } actions: { Button("重试") { revision += 1 } }
		} else if comments.isEmpty { ContentUnavailableView("暂无评论", systemImage: "bubble.left") }
		else {
			List {
				ForEach(comments) { c in
					VStack(alignment: .leading, spacing: 7) {
						Text(c.author.isEmpty ? "用户" : c.author).font(.subheadline.bold())
						Text(c.text).font(.body).textSelection(.enabled)
						HStack {
							if let date = c.date { Text(date, format: .dateTime.year().month().day()) }
							Spacer(); Label("\(c.likes)", systemImage: "hand.thumbsup")
						}.foregroundStyle(.secondary).font(.caption)
					}.padding(.vertical, 4)
				}
				if isLoading { ProgressView().frame(maxWidth: .infinity) }
				else if hasError { Button("加载失败，重试") { revision += 1 } }
				else if let nextOffset { Button("加载更多") { offset = nextOffset } }
			}.listStyle(.plain).scrollContentBackground(.hidden)
		}
	}

	private func resetPaging() { comments = []; nextOffset = nil; offset = 0; hasError = false; isLoading = true }
	private func select(_ platform: TrackCommentSource?, current: TrackCommentSource?) { guard platform != current else { return }; resetPaging(); selectedSource = platform }
	private func isCurrent(_ r: Request) -> Bool { r == currentRequest(for: resolvedSource(in: TrackCommentSource.sources(for: song))) }

	private func load(_ requested: Request) async {
		guard let source = requested.source else { isLoading = false; return }
		isLoading = true; hasError = false
		defer { if isCurrent(requested) { isLoading = false } }
		do {
			let page = try await appModel.trackCommentsService.page(for: source, offset: requested.offset)
			guard !Task.isCancelled, isCurrent(requested) else { return }
			var seen = Set(comments.map(\.id))
			comments.append(contentsOf: page.items.filter { seen.insert($0.id).inserted })
			nextOffset = page.nextOffset.flatMap { $0 > requested.offset ? $0 : nil }
		} catch { guard !Task.isCancelled, isCurrent(requested) else { return }; hasError = true }
	}
}
