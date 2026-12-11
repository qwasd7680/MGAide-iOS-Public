import SwiftUI
import SDWebImageSwiftUI
import UIKit

/// Window dimensions, rather than device identity, also handle Split View and Stage Manager.
enum AdaptiveLayout {
	static func columns(for width: CGFloat, minimumWidth: CGFloat = 380) -> [GridItem] {
		Array(repeating: GridItem(.flexible(), spacing: 16), count: width >= minimumWidth * 2 + 80 ? 2 : 1)
	}

	static func usesSplitPlayer(_ size: CGSize) -> Bool { size.width >= 760 && size.height >= 600 }

	static func playerArtworkSize(_ size: CGSize, showsSidePanel: Bool) -> CGFloat {
		let columnWidth = showsSidePanel ? size.width * 0.45 : min(size.width, 560)
		return max(72, min(columnWidth - 64, size.height - 380, 380))
	}
}

extension View {
	func readableContent(maxWidth: CGFloat = 1000) -> some View {
		frame(maxWidth: maxWidth).frame(maxWidth: .infinity)
	}

	/// Hydrate 风格的单行循环滚动文本。内容未超出容器时保持静态，并遵循“减少动态效果”设置。
	func marquee(leadingFade: CGFloat = 5, trailingFade: CGFloat = 5) -> some View {
		modifier(MarqueeModifier(leadingFade: leadingFade, trailingFade: trailingFade))
	}

	func themedPageBackground() -> some View {
		scrollContentBackground(.hidden)
			.listRowBackground(Color("DeafultTheme"))
			.background { Color("DefaultThemeBackground").ignoresSafeArea() }
			.toolbarBackground(Color("DefaultThemeBackground"), for: .navigationBar)
			.toolbarBackground(.visible, for: .navigationBar)
	}
}

/// Unified system share sheet (replaces duplicate UIActivityViewController wrappers across Player, Album, Gallery).
struct AppShareSheet: UIViewControllerRepresentable {
	let items: [Any]
	func makeUIViewController(context: Context) -> UIActivityViewController {
		UIActivityViewController(activityItems: items, applicationActivities: nil)
	}
	func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// Generic async list resource loader (replaces identical Market/Event/Article/QqGroups ViewModels).
@MainActor
final class AsyncResourceViewModel<Item>: ObservableObject {
	@Published var items: [Item] = []
	@Published var isLoading = false
	@Published var errorMessage: String?

	func load(force: Bool = false, _ fetch: () async throws -> [Item]) async {
		guard force || items.isEmpty else { return }
		guard !isLoading else { return }
		isLoading = true
		errorMessage = nil
		do { items = try await fetch() } catch { errorMessage = error.localizedDescription }
		isLoading = false
	}
}

/// Shared loading / error / empty state wrapper for async list screens.
struct AsyncResourceContainer<Content: View>: View {
	let isLoading: Bool
	let isEmpty: Bool
	let errorMessage: String?
	let loadingTitle: LocalizedStringKey
	let errorTitle: LocalizedStringKey
	let onRetry: () -> Void
	@ViewBuilder let content: () -> Content

	var body: some View {
		if isLoading && isEmpty {
			ProgressView(loadingTitle).frame(maxWidth: .infinity, maxHeight: .infinity)
		} else if let error = errorMessage, isEmpty {
			ContentUnavailableView {
				Label(errorTitle, systemImage: "wifi.exclamationmark")
			} description: {
				Text(error)
			} actions: {
				Button("重试", action: onRetry).buttonStyle(.borderedProminent)
			}
		} else {
			content()
		}
	}
}

private struct MarqueeModifier: ViewModifier {
	let leadingFade: CGFloat
	let trailingFade: CGFloat
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var contentSize = CGSize.zero
	@State private var containerSize = CGSize.zero
	@State private var contentOffsetX: CGFloat = 0

	func body(content: Content) -> some View {
		GeometryReader { container in
			ZStack(alignment: .leading) {
				if needsScrolling {
					ZStack(alignment: .leading) {
						content.fixedSize(horizontal: true, vertical: false)
						content.fixedSize(horizontal: true, vertical: false)
							.offset(x: contentSize.width + 40)
							.accessibilityHidden(true)
					}
					.offset(x: contentOffsetX)
					.animation(.linear(duration: max(7.5, contentSize.width / 28)).delay(2.5).repeatForever(autoreverses: false), value: contentOffsetX)
					.padding(.leading, -leadingFade)
					.padding(.trailing, -trailingFade)
					.mask(alignment: .leading) {
						HStack(spacing: 0) {
							LinearGradient(colors: [.black.opacity(0.25), .black], startPoint: .leading, endPoint: .trailing).frame(width: leadingFade)
							Rectangle()
							LinearGradient(colors: [.black, .black.opacity(0.25)], startPoint: .leading, endPoint: .trailing).frame(width: trailingFade)
						}
						.frame(width: containerSize.width + leadingFade + trailingFade, height: contentSize.height)
						.offset(x: -leadingFade)
					}
				} else {
					content.frame(maxWidth: .infinity, alignment: .leading)
				}
				content.fixedSize(horizontal: true, vertical: false).hidden()
					.background { GeometryReader { m in Color.clear.onChange(of: m.size, initial: true) { _, s in contentSize = s } } }
			}
			.onChange(of: container.size, initial: true) { _, s in containerSize = s }
			.onChange(of: needsScrolling, initial: true) { _, s in updateAnimation(shouldScroll: s) }
			.onChange(of: contentSize.width) { _, _ in if needsScrolling { updateAnimation(shouldScroll: true) } }
		}
		.frame(height: contentSize.height)
		.clipped()
	}

	private var needsScrolling: Bool { !reduceMotion && contentSize.width > containerSize.width && containerSize.width > 0 }

	private func updateAnimation(shouldScroll: Bool) {
		var tx = Transaction(); tx.disablesAnimations = true
		withTransaction(tx) { contentOffsetX = shouldScroll ? leadingFade : 0 }
		guard shouldScroll else { return }
		DispatchQueue.main.async { contentOffsetX = -contentSize.width - 40 + leadingFade }
	}
}

struct LoadingView: View {
	var body: some View {
		VStack(spacing: 16) {
			ProgressView().scaleEffect(1.5)
			Text("加载中...").font(.system(size: 16, weight: .medium)).foregroundColor(.secondary)
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.background(Color("DefaultThemeBackground"))
	}
}

struct ErrorView: View {
	let error: String?
	let onRetry: () -> Void
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	private static let animationData = NSDataAsset(name: "NetworkFailure")?.data

	var body: some View {
		VStack(spacing: 16) {
			if let data = Self.animationData {
				AnimatedImage(data: data, isAnimating: .constant(!reduceMotion))
					.resizable().scaledToFit().frame(width: 120, height: 120).accessibilityHidden(true)
			}
			Text("加载失败").font(.system(size: 18, weight: .bold))
			Text("暂时无法加载，请检查网络连接后重试").font(.system(size: 14)).foregroundColor(.secondary).multilineTextAlignment(.center)
			if let error { Text(error).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center) }
			Button(action: onRetry) {
				Text("重新尝试").font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
					.frame(width: 160).padding(.vertical, 12).background(Color.blue).cornerRadius(8)
			}
		}
		.padding(20)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.background(Color("DefaultThemeBackground"))
	}
}
