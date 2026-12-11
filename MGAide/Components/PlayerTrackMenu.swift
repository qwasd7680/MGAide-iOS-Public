import SwiftUI
import UIKit

enum PlayerImmersionMode: String, CaseIterable {
	case automatic, manual, always
	var title: String { switch self { case .automatic: "自动进入"; case .manual: "手动进入"; case .always: "永久沉浸" } }
}

struct PlayerTrackMenu: UIViewRepresentable {
	enum Action { case handheldLyrics, lyricsAppearance, download, video, comments, share; case immersion(PlayerImmersionMode) }

	struct Content: Equatable {
		let playbackKey: String
		let hasVideo, hasComments, isDownloaded: Bool
		let immersionMode: PlayerImmersionMode?
		let language: AppLanguage

		init(song: MusicItem, isDownloaded: Bool, immersionMode: PlayerImmersionMode?, language: AppLanguage) {
			self.playbackKey = song.playbackKey
			let link = song.bvLink.trimmingCharacters(in: .whitespacesAndNewlines)
			let validLink = URL(string: link).flatMap { ["http", "https", "bilibili"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
			let bv = song.bvId.trimmingCharacters(in: .whitespacesAndNewlines)
			self.hasVideo = validLink != nil || (!bv.isEmpty && URL(string: "https://www.bilibili.com/video/\(bv)") != nil)
			self.hasComments = !TrackCommentSource.sources(for: song).isEmpty
			self.isDownloaded = isDownloaded; self.immersionMode = immersionMode; self.language = language
		}
	}

	let song: MusicItem
	let isDownloaded: Bool
	let immersionMode: PlayerImmersionMode?
	let perform: (Action) -> Void

	func makeCoordinator() -> Coordinator { Coordinator() }

	func makeUIView(context: Context) -> UIButton {
		let button = UIButton(type: .system)
		var style = UIButton.Configuration.plain()
		style.image = UIImage(systemName: "ellipsis")
		style.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .body).applying(UIImage.SymbolConfiguration(weight: .semibold))
		style.baseForegroundColor = .white; style.contentInsets = .zero; style.cornerStyle = .fixed
		style.background.backgroundColor = UIColor.white.withAlphaComponent(0.16); style.background.cornerRadius = 17
		style.background.backgroundInsets = NSDirectionalEdgeInsets(top: 7, leading: 7, bottom: 7, trailing: 7)
		button.configuration = style; button.showsMenuAsPrimaryAction = true; button.accessibilityIdentifier = "player.more"
		return button
	}

	func updateUIView(_ button: UIButton, context: Context) {
		let language = AppLanguage.system.resolved(preferredLanguages: [context.environment.locale.identifier])
		context.coordinator.update(button, content: Content(song: song, isDownloaded: isDownloaded, immersionMode: immersionMode, language: language), perform: perform)
	}

	@MainActor
	final class Coordinator {
		private var content: Content?
		private var perform: ((Action) -> Void)?

		func update(_ button: UIButton, content: Content, perform: @escaping (Action) -> Void) {
			self.perform = perform
			guard self.content != content else { return }
			self.content = content
			let lang = content.language
			button.accessibilityLabel = lang.text("更多操作")
			func action(_ title: String, _ symbol: String, _ cmd: Action, disabled: Bool = false) -> UIAction {
				UIAction(title: lang.text(title), image: UIImage(systemName: symbol), attributes: disabled ? .disabled : []) { [weak self] _ in self?.perform?(cmd) }
			}
			var sections: [UIMenuElement] = []
			if let mode = content.immersionMode {
				let choices = PlayerImmersionMode.allCases.map { c in
					UIAction(title: lang.text(c.title), state: mode == c ? .on : .off) { [weak self] _ in self?.perform?(.immersion(c)) }
				}
				sections.append(UIMenu(title: lang.text("沉浸模式"), options: [.displayInline, .singleSelection], children: choices))
			}
			sections.append(UIMenu(options: .displayInline, children: [
				action("掌上歌词", "text.quote", .handheldLyrics), action("歌词外观", "textformat.size", .lyricsAppearance)
			]))
			var trackActions = [
				action(content.isDownloaded ? "已下载" : "下载歌曲", content.isDownloaded ? "checkmark.circle.fill" : "arrow.down.to.line", .download, disabled: content.isDownloaded),
				action("打开B站视频", "play.tv", .video, disabled: !content.hasVideo)
			]
			if content.hasComments { trackActions.append(action("歌曲评论", "bubble.left.and.bubble.right", .comments)) }
			trackActions.append(action("分享", "square.and.arrow.up", .share))
			sections.append(UIMenu(options: .displayInline, children: trackActions))
			let menu = UIMenu(children: sections)
			button.menu = menu; button.contextMenuInteraction?.updateVisibleMenu { _ in menu }
		}
	}
}
