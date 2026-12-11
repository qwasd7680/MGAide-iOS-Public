import SwiftUI
import Photos

struct AlbumImageCollection: Identifiable {
	let id = UUID()
	let title: String
	let images: [AlbumAsset]
	let initialIndex: Int
}

struct AlbumImageViewer: View {
	let collection: AlbumImageCollection
	@Environment(\.dismiss) private var dismiss
	@State private var currentIndex: Int
	@State private var resultMessage: String?
	@State private var transferTask: Task<Void, Never>?
	@State private var sharedFile: AlbumSharedFile?

	init(collection: AlbumImageCollection) {
		self.collection = collection
		_currentIndex = State(initialValue: min(max(collection.initialIndex, 0), max(collection.images.count - 1, 0)))
	}
	private var currentImage: AlbumAsset? { collection.images.indices.contains(currentIndex) ? collection.images[currentIndex] : nil }
	private var isWorking: Bool { transferTask != nil }

	var body: some View {
		NavigationStack {
			TabView(selection: $currentIndex) {
				ForEach(collection.images.indices, id: \.self) { i in
					Group {
						if abs(i - currentIndex) <= 1 { GalleryZoomableImage(url: URL(string: collection.images[i].url), scale: .constant(1), onTap: {}) }
						else { Color.clear }
					}.tag(i)
				}
			}
			.tabViewStyle(.page(indexDisplayMode: .never)).background(Color.black.ignoresSafeArea())
			.navigationTitle(collection.title).navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
				ToolbarItem(placement: .primaryAction) { Button { exportImage(sharing: true) } label: { Image(systemName: "square.and.arrow.up") }.disabled(isWorking || currentImage == nil).accessibilityLabel("分享当前图片") }
				ToolbarItemGroup(placement: .bottomBar) {
					Button { currentIndex -= 1 } label: { Image(systemName: "chevron.left") }.disabled(currentIndex == 0).accessibilityLabel("上一页")
					Spacer()
					VStack(spacing: 2) {
						if let currentImage, !currentImage.title.isEmpty { Text(currentImage.title).font(.caption).lineLimit(1) }
						Text("\(collection.images.isEmpty ? 0 : currentIndex + 1) / \(collection.images.count)").font(.caption.monospacedDigit())
					}
					Spacer()
					Button { currentIndex += 1 } label: { Image(systemName: "chevron.right") }.disabled(currentIndex >= collection.images.count - 1).accessibilityLabel("下一页")
					Button { exportImage(sharing: false) } label: { if isWorking { ProgressView() } else { Image(systemName: "arrow.down.to.line") } }.disabled(isWorking || currentImage == nil).accessibilityLabel("保存当前图片")
				}
			}
			.alert("图片", isPresented: Binding(get: { resultMessage != nil }, set: { if !$0 { resultMessage = nil } })) { Button("好", role: .cancel) {} } message: { Text(resultMessage ?? "") }
			.sheet(item: $sharedFile) { AppShareSheet(items: [$0.url]) }
			.onChange(of: sharedFile?.url) { oldURL, _ in if let oldURL { Task { await GalleryMediaFileStore.shared.remove(oldURL) } } }
		}.preferredColorScheme(.dark).onDisappear { transferTask?.cancel() }
	}
	private func exportImage(sharing: Bool) {
		guard !isWorking, let url = currentImage.flatMap({ URL(string: $0.url) }) else { return }
		transferTask = Task { @MainActor in
			defer { transferTask = nil }
			var localFile: URL?
			do {
				if !sharing, ![.authorized, .limited].contains(await PHPhotoLibrary.requestAuthorization(for: .addOnly)) { resultMessage = "请在系统设置中允许添加照片。"; return }
				let file = try await GalleryMediaFileStore.shared.download(from: url, fallbackExtension: "jpg")
				localFile = file
				try Task.checkCancellation()
				if sharing { sharedFile = AlbumSharedFile(url: file); localFile = nil } else {
					try await PHPhotoLibrary.shared().performChanges { PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: file, options: nil) }
					if !Task.isCancelled { resultMessage = "已保存到相册" }
				}
			} catch { if !Task.isCancelled { resultMessage = "操作失败：\(error.localizedDescription)" } }
			if let localFile { await GalleryMediaFileStore.shared.remove(localFile) }
		}
	}
}
