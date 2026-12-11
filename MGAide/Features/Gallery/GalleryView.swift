import SwiftUI
import SDWebImageSwiftUI
import SDWebImage
import AVKit
import Photos
import UIKit
import UniformTypeIdentifiers

struct GalleryView: View {
	@StateObject private var viewModel = GalleryViewModel(); @EnvironmentObject private var appModel: AppModel
	@State private var selectedSection: GallerySection?; @State private var showSearch = false; @State private var animatedSections: Set<String> = []
	var body: some View {
		VStack(spacing: 0) {
			ScrollView(.horizontal, showsIndicators: false) {
				HStack(spacing: 8) {
					ForEach(GalleryCategory.allCases) { cat in
						let selected = viewModel.selectedCategory == cat
						Button { viewModel.selectedCategory = cat } label: {
							Group { if cat == .home { Image(systemName: "house.fill") } else { Text(LocalizedStringKey(cat.rawValue)) } }
								.font(.subheadline.weight(.semibold)).foregroundStyle(selected ? Color.white : Color.primary.opacity(0.72)).padding(.vertical, 8).frame(minHeight: 36).padding(.horizontal, cat == .home ? 14 : 20)
								.background(selected ? Color.accentColor : Color.secondary.opacity(0.12), in: Capsule()).frame(minHeight: 44).contentShape(Rectangle())
						}.buttonStyle(.plain).accessibilityLabel(Text(LocalizedStringKey(cat.rawValue))).accessibilityAddTraits(selected ? .isSelected : [])
					}
				}.padding(.horizontal, 20).padding(.vertical, 2)
			}.background(Color("DefaultThemeBackground")).fixedSize(horizontal: false, vertical: true)
			Divider()
			GeometryReader { proxy in
				AsyncResourceContainer(isLoading: viewModel.isLoading, isEmpty: viewModel.items.isEmpty, errorMessage: viewModel.error, loadingTitle: "正在加载图库…", errorTitle: "图库加载失败", onRetry: { Task { await viewModel.load(using: appModel.apiClient) } }) {
					ScrollView {
						if viewModel.selectedCategory == .home {
							LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: proxy.size.width >= 600 ? 2 : 1), alignment: .leading, spacing: 16) {
								ForEach(viewModel.sections) { section in
									VStack(alignment: .leading, spacing: 10) {
										Text(section.title).font(.system(size: 20, weight: .bold)).lineLimit(1)
										Button { selectedSection = section } label: { GalleryStackedWallpaperRow(items: section.previewItems, totalCount: section.totalCount, shouldAnimate: !animatedSections.contains(section.id), onAnimated: { animatedSections.insert(section.id) }).frame(height: 180).contentShape(Rectangle()) }.buttonStyle(.plain)
									}.padding(.top, 18)
								}
							}.padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
						} else if viewModel.filteredItems.isEmpty { ContentUnavailableView("暂无内容", systemImage: "photo.on.rectangle.angled").frame(maxWidth: .infinity).frame(height: max(proxy.size.height * 0.62, 320)).padding(.bottom, 24) }
						else { GalleryMasonryGrid(items: viewModel.filteredItems, columns: galleryColumnCount(for: proxy.size.width, isEmoji: viewModel.selectedCategory == .emoji), showLiveBadge: [.portrait, .landscape, .watch, .live].contains(viewModel.selectedCategory)).padding(.bottom, 24) }
					}.id(viewModel.selectedCategory).clipped()
				}
			}
		}.themedPageBackground().navigationTitle("图库").navigationBarTitleDisplayMode(.inline).toolbar(.visible, for: .navigationBar)
		.toolbar { ToolbarItem(placement: .topBarTrailing) { Button { showSearch = true } label: { Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .semibold)).frame(width: 34, height: 34) }.accessibilityLabel("搜索图库") } }
		.navigationDestination(item: $selectedSection) { s in GeometryReader { p in ScrollView { GalleryMasonryGrid(items: s.items, columns: galleryColumnCount(for: p.size.width), showLiveBadge: true) } }.themedPageBackground().navigationTitle(s.title).navigationBarTitleDisplayMode(.inline) }
		.navigationDestination(isPresented: $showSearch) { GallerySearchView(items: viewModel.items) }.task { await viewModel.load(using: appModel.apiClient) }
	}
}
private struct GalleryStackedWallpaperRow: View {
	let items: [WallpaperItem]; let totalCount: Int; let shouldAnimate: Bool; let onAnimated: () -> Void
	@Environment(\.accessibilityReduceMotion) private var reduceMotion; @State private var appeared = false; @State private var reportedAnimation = false
	var body: some View {
		GeometryReader { p in
			let display = Array(items.prefix(items.isEmpty ? 0 : min(items.count, p.size.width >= 520 ? 5 : (p.size.width >= 360 ? 4 : 3)))), n = max(display.count, 1), overlap: CGFloat = 40
			let cardW = min(p.size.height * 0.7, (p.size.width + overlap * CGFloat(n - 1)) / CGFloat(n)), cardH = min(cardW / 0.7, p.size.height)
			let originX = (p.size.width - (cardW * CGFloat(n) - overlap * CGFloat(n - 1))) / 2, originY = (p.size.height - cardH) / 2
			ZStack(alignment: .topLeading) {
				ForEach(Array(display.enumerated()), id: \.element.id) { index, item in
					let overflow = index == display.count - 1 && totalCount > display.count, visible = reduceMotion || !shouldAnimate || appeared
					ZStack {
						WebImage(url: item.displayImageURL) { $0.resizable().scaledToFill() } placeholder: { gallerySkeleton }.frame(maxWidth: .infinity, maxHeight: .infinity).blur(radius: overflow ? 9 : 0)
						if overflow { Color.black.opacity(0.42); Text("+\(totalCount - (display.count - 1))").font(.system(size: 24, weight: .bold)).foregroundStyle(.white) } else if item.isLive { liveOverlay(iconSize: 25, shimmerOpacity: 0.12) }
					}.background(Color.secondary.opacity(0.12)).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).frame(width: cardW, height: cardH)
					.rotationEffect(.degrees(visible ? galleryVariation(item.id, salt: 1, lower: -8, upper: 8) : 30))
					.offset(x: originX + (cardW - overlap) * CGFloat(index) + (visible ? 0 : p.size.width + cardW), y: originY + galleryVariation(item.id, salt: 2, lower: -10, upper: 10))
					.opacity(visible ? 1 : 0).zIndex(Double(index)).animation(.easeInOut(duration: 0.6).delay(Double(index) * 0.12), value: appeared)
				}
			}.onAppear {
				guard shouldAnimate, !reduceMotion else { onAnimated(); return }
				appeared = true; guard !reportedAnimation else { return }; reportedAnimation = true
				Task { @MainActor in try? await Task.sleep(nanoseconds: UInt64(max(display.count - 1, 0)) * 120_000_000 + 650_000_000); onAnimated() }
			}
		}
	}
}
private struct GalleryMasonryGrid: View {
	let items: [WallpaperItem]; let columns: Int; let showLiveBadge: Bool; @State private var selectedItem: WallpaperItem?
	var body: some View {
		let count = max(columns, 1), distributed = items.reduce(into: (Array(repeating: [WallpaperItem](), count: count), Array(repeating: CGFloat(0), count: count))) { s, item in guard let i = s.1.indices.min(by: { s.1[$0] < s.1[$1] }) else { return }; s.0[i].append(item); s.1[i] += 1 / item.masonryAspectRatio }.0
		HStack(alignment: .top, spacing: 14) {
			ForEach(distributed.indices, id: \.self) { col in
				LazyVStack(spacing: 14) {
					ForEach(distributed[col]) { item in
						Button { selectedItem = item } label: { ZStack { AspectWebImage(url: item.displayImageURL, initialRatio: item.masonryAspectRatio, animateRatio: true); if item.isLive && showLiveBadge { liveOverlay(iconSize: 34, shimmerOpacity: 0.14) } }.background(Color.secondary.opacity(0.12)).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)) }
							.buttonStyle(.plain).rotationEffect(.degrees(galleryVariation(item.id, salt: 11, lower: -6, upper: 6))).offset(x: galleryVariation(item.id, salt: 12, lower: -6, upper: 6), y: galleryVariation(item.id, salt: 13, lower: -6, upper: 6))
					}
				}
			}
		}.padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 12).fullScreenCover(item: $selectedItem) { GalleryMediaViewer(item: $0) }
	}
}
private struct GallerySearchView: View {
	let items: [WallpaperItem]; @Environment(\.dismiss) private var dismiss; @State private var query = ""; @FocusState private var searchFocused: Bool
	private var results: [WallpaperItem] { let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(); return q.isEmpty ? Array(items.prefix(60)) : items.filter { [$0.pid, $0.title, $0.author, $0.source, $0.date, $0.type, $0.tags.joined(separator: " ")].contains { $0.lowercased().contains(q) } } }
	var body: some View {
		GeometryReader { p in
			VStack(spacing: 0) {
				HStack(spacing: 12) {
					HStack(spacing: 8) {
						Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .semibold)).foregroundStyle(.secondary)
						TextField("输入关键词开始搜索", text: $query).font(.system(size: 14)).focused($searchFocused).submitLabel(.search)
						if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain) }
					}.padding(.horizontal, 15).frame(height: 38).background(.thinMaterial, in: Capsule())
					Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).frame(width: 38, height: 38).background(.thinMaterial, in: Circle()) }.buttonStyle(.plain).accessibilityLabel("关闭")
				}.padding(.horizontal, 20).padding(.vertical, 8)
				if results.isEmpty && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { ContentUnavailableView.search(text: query).frame(maxWidth: .infinity, maxHeight: .infinity) }
				else { ScrollView { GalleryMasonryGrid(items: results, columns: galleryColumnCount(for: p.size.width), showLiveBadge: true) }.scrollDismissesKeyboard(.interactively) }
			}
		}.themedPageBackground().toolbar(.hidden, for: .navigationBar).navigationBarBackButtonHidden(true).onAppear { searchFocused = true }
	}
}
private struct GalleryMediaViewer: View {
	let item: WallpaperItem; @Environment(\.dismiss) private var dismiss; @Environment(\.openURL) private var openURL
	@State private var player: AVPlayer?; @State private var scale: CGFloat = 1; @State private var barsVisible = true; @State private var showDetails = false
	@State private var alertMessage: String?; @State private var activeExport: Bool?; @State private var sharedFile: SharePayload?; @State private var exportTask: Task<Void, Never>?
	private struct SharePayload: Identifiable { let id = UUID(); let url: URL }
	private var mediaURL: URL? { item.viewerURLs.first }
	var body: some View {
		GeometryReader { proxy in
			ZStack {
				Color.black.ignoresSafeArea()
				Group {
					if item.isComic, !item.viewerURLs.isEmpty { ScrollView { LazyVStack(spacing: 0) { ForEach(item.viewerURLs, id: \.absoluteString) { AspectWebImage(url: $0, darkPlaceholder: true).frame(maxWidth: .infinity).onTapGesture { barsVisible.toggle() } } } }.scrollIndicators(.hidden) }
					else if item.isLive, let mediaURL { VideoPlayer(player: player).onAppear { let p = AVPlayer(url: mediaURL); player = p; p.play() } }
					else { GalleryZoomableImage(url: mediaURL ?? item.displayImageURL, scale: $scale) { barsVisible.toggle() } }
				}.frame(maxWidth: .infinity, maxHeight: .infinity)
				if barsVisible { viewerChrome(insets: proxy.safeAreaInsets).transition(.opacity) }
			}
		}.background(Color.black.ignoresSafeArea()).statusBarHidden(!barsVisible).animation(.easeInOut(duration: 0.2), value: barsVisible)
		.alert("保存结果", isPresented: Binding(get: { alertMessage != nil }, set: { if !$0 { alertMessage = nil } })) { Button("确定", role: .cancel) {} } message: { Text(alertMessage ?? "") }
		.sheet(isPresented: $showDetails) { detailsSheet.presentationDetents([.medium, .large]).presentationDragIndicator(.visible) }
		.sheet(item: $sharedFile) { AppShareSheet(items: [$0.url]) }
		.onChange(of: sharedFile?.url) { oldURL, _ in if let oldURL { Task { await GalleryMediaFileStore.shared.remove(oldURL) } } }
		.onDisappear { player?.pause(); player = nil; exportTask?.cancel(); if let url = sharedFile?.url { Task { await GalleryMediaFileStore.shared.remove(url) } } }
	}
	private func glassPill<C: View>(width: CGFloat, @ViewBuilder content: () -> C) -> some View { content().foregroundStyle(.primary).frame(width: width, height: 44).background(.ultraThinMaterial, in: Capsule()).shadow(color: .black.opacity(0.25), radius: 8, y: 3) }
	private func circleButton(_ icon: String?, action: @escaping () -> Void) -> some View { Button(action: action) { glassPill(width: 44) { if let icon { Image(systemName: icon).font(.system(size: 17, weight: .semibold)) } else { ProgressView().tint(.primary) } } }.buttonStyle(.plain) }
	private func viewerChrome(insets: EdgeInsets) -> some View {
		VStack {
			HStack {
				circleButton("chevron.left") { dismiss() }; Spacer()
				glassPill(width: 160) { VStack(spacing: 1) { Text(item.title.isEmpty ? item.author : item.title).font(.system(size: 13, weight: .bold)).lineLimit(1); if !item.author.isEmpty, item.author != "未知", item.author != item.title { Text(item.author).font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary).lineLimit(1) } } }; Spacer()
				if let sourceURL = item.sourceURL { circleButton("arrow.up.right") { openURL(sourceURL) } } else { Color.clear.frame(width: 44, height: 44) }
			}.padding(.horizontal, 20).padding(.top, max(insets.top, 12) + 12)
			Spacer()
			HStack {
				circleButton(activeExport == true ? nil : "square.and.arrow.up") { exportMedia(sharing: true) }.disabled(activeExport != nil); Spacer()
				Button { exportMedia(sharing: false) } label: { glassPill(width: 120) { HStack(spacing: 8) { if activeExport == false { ProgressView().tint(.primary) } else { Image(systemName: "arrow.down"); Text("保存").font(.system(size: 14, weight: .bold)) } } } }.buttonStyle(.plain).disabled(activeExport != nil); Spacer()
				circleButton("info") { showDetails = true }
			}.padding(.horizontal, 20).padding(.bottom, max(insets.bottom, 20) + 16)
		}
	}
	private var detailsSheet: some View {
		let rows: [(String, String, URL?)] = [(!item.title.isEmpty && item.title != "无描述") ? ("标题", item.title, nil) : nil, (!item.author.isEmpty && item.author != "未知") ? ("作者", item.author, nil) : nil, !item.date.isEmpty ? ("日期", item.date, nil) : nil, !item.pid.isEmpty ? ("ID", item.pid, nil) : nil, !item.tags.isEmpty ? ("标签", item.tags.joined(separator: "、"), nil) : nil, !item.source.isEmpty ? ("来源", item.source, item.sourceURL) : nil].compactMap { $0 }
		return NavigationStack {
			ScrollView {
				LazyVStack(spacing: 12) { ForEach(Array(rows.enumerated()), id: \.offset) { _, r in HStack(spacing: 16) { Text(r.0).foregroundStyle(.secondary).frame(width: 72, alignment: .leading); if let l = r.2 { Link(r.1, destination: l).foregroundStyle(Color.accentColor).frame(maxWidth: .infinity, alignment: .leading) } else { Text(r.1).foregroundStyle(.primary).frame(maxWidth: .infinity, alignment: .leading) } }.font(.system(size: 16, weight: .medium)).lineLimit(2).padding(.horizontal, 20).frame(minHeight: 70).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous)) } }.padding(.horizontal, 20).padding(.vertical, 12)
			}.themedPageBackground().navigationTitle("详情").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .topBarLeading) { Button("关闭") { showDetails = false } } }
		}
	}
	private func exportMedia(sharing: Bool) {
		guard let mediaURL else { if !sharing { alertMessage = "无效链接" }; return }
		activeExport = sharing; exportTask = Task { @MainActor in
			defer { activeExport = nil }; var localFile: URL?
			do {
				if !sharing, ![.authorized, .limited].contains(await PHPhotoLibrary.requestAuthorization(for: .addOnly)) { alertMessage = "保存失败：未获得相册保存权限，请在系统设置中允许添加照片。"; return }
				let file = try await GalleryMediaFileStore.shared.download(from: mediaURL, fallbackExtension: item.isLive ? "mp4" : "jpg"); localFile = file; try Task.checkCancellation()
				if sharing { sharedFile = SharePayload(url: file); localFile = nil } else { try await PHPhotoLibrary.shared().performChanges { PHAssetCreationRequest.forAsset().addResource(with: item.isLive ? .video : .photo, fileURL: file, options: nil) }; if !Task.isCancelled { alertMessage = "已保存到相册" } }
			} catch { if !Task.isCancelled { alertMessage = "\(sharing ? "分享准备" : "保存")失败：\(error.localizedDescription)" } }
			if let localFile { await GalleryMediaFileStore.shared.remove(localFile) }
		}
	}
}
actor GalleryMediaFileStore {
	static let shared = GalleryMediaFileStore(); private let rootDirectory: URL
	init(rootDirectory: URL = FileManager.default.temporaryDirectory.appendingPathComponent("MGAide Gallery Exports", isDirectory: true)) { self.rootDirectory = rootDirectory }
	func download(from url: URL, fallbackExtension: String) async throws -> URL {
		try Task.checkCancellation(); let (tempURL, res) = try await URLSession.shared.download(from: url); defer { try? FileManager.default.removeItem(at: tempURL) }; try Task.checkCancellation()
		guard let http = res as? HTTPURLResponse, 200..<300 ~= http.statusCode else { throw URLError(.badServerResponse) }
		let mimeExt = res.mimeType.flatMap { ($0.hasPrefix("image/") || $0.hasPrefix("video/")) ? UTType(mimeType: $0)?.preferredFilenameExtension : nil }
		return try stageDownloadedFile(tempURL, fileExtension: [mimeExt, res.suggestedFilename.map { ($0 as NSString).pathExtension }, url.pathExtension].compactMap { $0 }.first { !$0.isEmpty } ?? fallbackExtension)
	}
	func stageDownloadedFile(_ temporaryURL: URL, fileExtension: String) throws -> URL {
		let dir = rootDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		do {
			let safeExt = fileExtension.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
			let dst = dir.appendingPathComponent("media").appendingPathExtension(safeExt.isEmpty ? "bin" : safeExt); try FileManager.default.moveItem(at: temporaryURL, to: dst); return dst
		} catch { try? FileManager.default.removeItem(at: dir); throw error }
	}
	func remove(_ fileURL: URL) { let dir = fileURL.deletingLastPathComponent(); guard dir.deletingLastPathComponent().standardizedFileURL == rootDirectory.standardizedFileURL else { return }; try? FileManager.default.removeItem(at: dir) }
}
private var gallerySkeleton: some View { Color.secondary.opacity(0.14).overlay { GalleryShimmerOverlay(opacity: 0.24) } }
@ViewBuilder private func liveOverlay(iconSize: CGFloat, shimmerOpacity: Double) -> some View { GalleryShimmerOverlay(opacity: shimmerOpacity); Image(systemName: "play.circle.fill").font(.system(size: iconSize, weight: .semibold)).foregroundStyle(.white).shadow(color: .black.opacity(0.38), radius: 5) }
private struct AspectWebImage: View {
	let url: URL?; var animateRatio = false; var darkPlaceholder = false; @State private var aspectRatio: CGFloat
	init(url: URL?, initialRatio: CGFloat = 0.7, animateRatio: Bool = false, darkPlaceholder: Bool = false) { self.url = url; self.animateRatio = animateRatio; self.darkPlaceholder = darkPlaceholder; _aspectRatio = State(initialValue: initialRatio) }
	var body: some View {
		WebImage(url: url) { $0.resizable().scaledToFill() } placeholder: { if darkPlaceholder { Color.black } else { gallerySkeleton } }.onSuccess { img, _, _ in
			guard img.size.width > 0, img.size.height > 0 else { return }; let r = img.size.width / img.size.height; guard r.isFinite, r > 0, abs(r - aspectRatio) > 0.01 else { return }
			if animateRatio { withAnimation(.easeOut(duration: 0.2)) { aspectRatio = r } } else { aspectRatio = r }
		}.aspectRatio(aspectRatio, contentMode: .fit)
	}
}
private struct GalleryShimmerOverlay: View {
	let opacity: Double; @Environment(\.accessibilityReduceMotion) private var reduceMotion; @State private var progress: CGFloat = -1
	var body: some View { GeometryReader { p in LinearGradient(colors: [.clear, .white.opacity(opacity), .clear], startPoint: .top, endPoint: .bottom).frame(width: max(p.size.width * 0.62, 30)).rotationEffect(.degrees(18)).offset(x: progress * p.size.width * 1.8) }.clipped().allowsHitTesting(false).onAppear { if !reduceMotion { withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) { progress = 1 } } } }
}
private enum GalleryImageLoadState: Equatable { case loading, loaded, failed(String) }
struct GalleryZoomableImage: View {
	let url: URL?; @Binding var scale: CGFloat; let onTap: () -> Void; @State private var loadState: GalleryImageLoadState = .loading; @State private var requestID = UUID()
	private var failureSymbol: String { if #available(iOS 18.0, *) { return "photo.badge.exclamationmark" }; return "exclamationmark.triangle" }
	var body: some View {
		ZStack {
			ZoomableImage(url: url, scale: $scale, requestID: requestID, onLoadStateChange: { loadState = $0 }, onTap: onTap)
			if case .loading = loadState { ProgressView("正在加载原图…").tint(.white).foregroundStyle(.white).allowsHitTesting(false) }
			else if case .failed(let msg) = loadState { VStack(spacing: 16) { Label("图片加载失败", systemImage: failureSymbol).font(.headline); Text(msg).font(.subheadline).multilineTextAlignment(.center); Button("重试") { loadState = .loading; requestID = UUID() }.buttonStyle(.borderedProminent) }.foregroundStyle(.white).padding(32) }
		}
	}
}
private struct ZoomableImage: UIViewRepresentable {
	let url: URL?; @Binding var scale: CGFloat; let requestID: UUID; let onLoadStateChange: (GalleryImageLoadState) -> Void; let onTap: () -> Void
	func makeUIView(context: Context) -> ZoomScrollView { let v = ZoomScrollView(); updateUIView(v, context: context); return v }
	func updateUIView(_ v: ZoomScrollView, context: Context) { v.onTap = onTap; v.onLoadStateChange = onLoadStateChange; v.onScaleChange = { scale = $0 }; v.load(url: url, requestID: requestID) }
}
private final class ZoomScrollView: UIScrollView, UIScrollViewDelegate {
	let zoomView = UIView(), imageView = UIImageView(); var onLoadStateChange: ((GalleryImageLoadState) -> Void)?; var onScaleChange: ((CGFloat) -> Void)?; var onTap: (() -> Void)?
	private var lastBoundsSize: CGSize = .zero; private var loadedURL: URL?; private var loadedRequestID: UUID?; private var imageOperation: SDWebImageOperation?
	override init(frame: CGRect) { super.init(frame: frame); configure() }; required init?(coder: NSCoder) { super.init(coder: coder); configure() }; deinit { imageOperation?.cancel() }
	private func configure() {
		delegate = self; backgroundColor = .black; showsVerticalScrollIndicator = false; showsHorizontalScrollIndicator = false; contentInsetAdjustmentBehavior = .never; minimumZoomScale = 1; maximumZoomScale = 5; bouncesZoom = true; decelerationRate = .fast; delaysContentTouches = false
		zoomView.clipsToBounds = true; imageView.contentMode = .scaleAspectFit; zoomView.addSubview(imageView); addSubview(zoomView)
		let single = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap)), double = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:))); double.numberOfTapsRequired = 2; single.require(toFail: double); addGestureRecognizer(single); addGestureRecognizer(double)
	}
	func load(url: URL?, requestID: UUID) {
		guard url != loadedURL || requestID != loadedRequestID else { return }; loadedURL = url; loadedRequestID = requestID; imageOperation?.cancel(); setImage(nil)
		DispatchQueue.main.async { [weak self] in guard let self, self.loadedURL == url, self.loadedRequestID == requestID else { return }; self.onScaleChange?(1); self.onLoadStateChange?(url == nil ? .failed("图片链接无效") : .loading) }
		guard let url else { return }
		imageOperation = SDWebImageManager.shared.loadImage(with: url, options: [.retryFailed, .highPriority], progress: nil) { [weak self] img, _, err, _, done, _ in
			guard done else { return }; DispatchQueue.main.async { guard let self, self.loadedURL == url, self.loadedRequestID == requestID else { return }; if let img { self.setImage(img); self.onLoadStateChange?(.loaded) } else { self.onLoadStateChange?(.failed(err?.localizedDescription ?? "无法读取图片，请重试。")) } }
		}
	}
	func setImage(_ image: UIImage?) { imageView.image = image; setZoomScale(minimumZoomScale, animated: false); contentOffset = .zero; lastBoundsSize = .zero; setNeedsLayout() }
	override func layoutSubviews() {
		super.layoutSubviews(); guard let image = imageView.image else { return }
		if bounds.size != lastBoundsSize { if lastBoundsSize != .zero { setZoomScale(minimumZoomScale, animated: false) }; lastBoundsSize = bounds.size }
		guard zoomScale <= minimumZoomScale + 0.01 else { centerZoomView(); return }
		let fit = AVMakeRect(aspectRatio: image.size, insideRect: CGRect(origin: .zero, size: bounds.size)); zoomView.frame = CGRect(origin: .zero, size: fit.size); imageView.frame = zoomView.bounds; contentSize = fit.size; centerZoomView(resetOffset: true)
	}
	func centerZoomView(resetOffset: Bool = false) { let h = max((bounds.width - contentSize.width) / 2, 0), v = max((bounds.height - contentSize.height) / 2, 0); contentInset = UIEdgeInsets(top: v, left: h, bottom: v, right: h); if resetOffset { contentOffset = CGPoint(x: -h, y: -v) } }
	func viewForZooming(in scrollView: UIScrollView) -> UIView? { zoomView }; func scrollViewDidZoom(_ scrollView: UIScrollView) { centerZoomView(); onScaleChange?(zoomScale) }; @objc private func handleSingleTap() { onTap?() }
	@objc private func handleDoubleTap(_ g: UITapGestureRecognizer) {
		guard imageView.image != nil else { return }; if zoomScale > minimumZoomScale + 0.01 { setZoomScale(minimumZoomScale, animated: true); return }
		let t = min(2.6, maximumZoomScale), p = g.location(in: zoomView), w = bounds.width / t, h = bounds.height / t; zoom(to: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), animated: true)
	}
}
private func galleryColumnCount(for width: CGFloat, isEmoji: Bool = false) -> Int { let b = width < 600 ? 2 : (width < 840 ? 3 : (width < 1000 ? 4 : 5)); return isEmoji ? b + (width < 600 ? 1 : 2) : b }
private func galleryVariation(_ id: String, salt: UInt64, lower: CGFloat, upper: CGFloat) -> CGFloat { var h: UInt64 = 1_469_598_103_934_665_603 ^ salt; for s in id.unicodeScalars { h ^= UInt64(s.value); h &*= 1_099_511_628_211 }; return lower + (upper - lower) * (CGFloat(h % 10_000) / 9_999) }
extension WallpaperItem { var masonryAspectRatio: CGFloat { isPortrait ? 0.6 : (isLandscape ? 1.5 : (isWatch ? 1 : 0.7)) } }
