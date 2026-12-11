import SwiftUI

struct MaterialView: View {
	@ObservedObject private var service = MaterialService.shared
	@Environment(\.scenePhase) private var scenePhase

	var body: some View {
		GeometryReader { geo in
			let isWide = geo.size.width > 700
			ScrollView {
				LazyVGrid(columns: AdaptiveLayout.columns(for: min(geo.size.width, 1200)), spacing: isWide ? 12 : 10) {
					ForEach(service.items) { item in
						MaterialItemCard(item: item, isDownloading: service.downloadProgress[item.index] != nil,
							downloadProgress: service.downloadProgress[item.index] ?? 0, isDownloaded: service.isDownloaded(item),
							isPreviewing: service.previewingURL == item.url, previewProgress: service.previewingURL == item.url ? service.previewProgress : 0,
							onDownload: { Task { await service.download(item) } }, onTogglePreview: { service.togglePreview(item) })
					}
				}
				.padding(.horizontal, isWide ? 48 : 16).padding(.vertical, 12)
			}
		}
		.overlay {
			if service.items.isEmpty {
				if service.isLoading { ProgressView("正在加载…") }
				else if service.loadFailed {
					ContentUnavailableView { Label("素材加载失败", systemImage: "wifi.exclamationmark") } actions: {
						Button("重试") { Task { await service.load() } }
					}
				} else { ContentUnavailableView("暂无素材", systemImage: "waveform") }
			}
		}
		.scrollContentBackground(.hidden).background(Color("DefaultThemeBackground"))
		.task { await service.load() }
		.onDisappear { service.stopPreview() }
		.onChange(of: scenePhase) { _, phase in if phase == .active { service.refreshDownloadedState() } }
	}
}

struct MaterialItemCard: View {
	let item: MaterialItem
	let isDownloading: Bool, downloadProgress: Double, isDownloaded: Bool, isPreviewing: Bool, previewProgress: Double
	let onDownload: () -> Void, onTogglePreview: () -> Void

	var body: some View {
		HStack(spacing: 12) {
			VStack(alignment: .leading, spacing: 4) {
				Text("\(item.index). \(item.title)").font(.subheadline.weight(.semibold)).lineLimit(2)
				if let tips = item.tips, !tips.isEmpty { Text(tips).font(.caption).foregroundColor(.secondary).lineLimit(2) }
			}
			Spacer()
			if isDownloaded {
				Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundColor(.green)
			} else {
				ringButton(fill: Color(.systemGray5), ring: .accentColor, progress: downloadProgress, showRing: isDownloading, action: onDownload) {
					if isDownloading { Text("\(Int(downloadProgress * 100))%").font(.system(size: 10, weight: .medium)) }
					else { Image(systemName: "arrow.down").font(.system(size: 14, weight: .medium)).foregroundColor(.primary) }
				}.disabled(isDownloading)
			}
			ringButton(fill: .accentColor, ring: .white, progress: isPreviewing ? previewProgress : 0, showRing: isPreviewing, action: onTogglePreview) {
				Image(systemName: isPreviewing ? "stop.fill" : "play.fill").font(.system(size: 12)).foregroundColor(.white)
			}
		}
		.padding(14).background(Color("DeafultTheme")).clipShape(RoundedRectangle(cornerRadius: 16))
	}

	private func ringButton<C: View>(fill: Color, ring: Color, progress: Double, showRing: Bool, action: @escaping () -> Void, @ViewBuilder content: () -> C) -> some View {
		Button(action: action) {
			ZStack {
				Circle().fill(fill).frame(width: 36, height: 36)
				if showRing { Circle().trim(from: 0, to: progress).stroke(ring, lineWidth: 3).frame(width: 36, height: 36).rotationEffect(.degrees(-90)) }
				content()
			}
		}
	}
}
