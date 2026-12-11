import SwiftUI
import SDWebImageSwiftUI
import PhotosUI
import UniformTypeIdentifiers
import QuickLook
import ImageIO
import AVFoundation

struct RadarChatView: View {
	private struct UIState {
		var input = ""; var sending = false, showAttachments = false, showStickers = false, showFiles = false, showCamera = false, requestingCamera = false
		var loadingStickers = false, stickerLoadFailed = false, isVisible = false, isNearBottom = true; var stickerReload = 0, unreadCount = 0
		var photo: PhotosPickerItem?; var previewURL: URL?; var mediaTask: Task<Void, Never>?; var stickers: [WallpaperItem] = []; var pendingVoice: (data: Data, seconds: Int)?
	}
	@ObservedObject var viewModel: RadarViewModel; let peer: RadarUser
	@StateObject private var audio = RadarChatAudioController()
	@Environment(\.dismiss) private var dismiss; @Environment(\.accessibilityReduceMotion) private var reduceMotion
	@FocusState private var inputFocused: Bool; @State private var ui = UIState()

	private var messages: [ChatMessage] { viewModel.chatMessages[peer.deviceId] ?? viewModel.getMessages(for: peer.deviceId) }
	private var currentPeer: RadarUser { viewModel.discoveredUsers.first { $0.deviceId == peer.deviceId } ?? peer }
	private var displayName: String { currentPeer.name.isEmpty ? "附近的朋友" : currentPeer.name }
	private var textLength: Int { ui.input.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count }
	private var canSend: Bool { viewModel.isScanning && viewModel.host(for: peer) != nil && !ui.sending && !audio.isRecording && !audio.isRequestingPermission && !ui.requestingCamera }
	private var statusText: String {
		guard viewModel.isScanning else { return "雷达已关闭" }
		if viewModel.chatState == .starting { return "正在准备聊天…" }
		guard viewModel.chatState == .ready else { return "聊天服务暂不可用" }
		guard viewModel.host(for: peer) != nil else { return "等待局域网地址" }
		return viewModel.discoveredUsers.contains { $0.deviceId == peer.deviceId } ? "局域网聊天" : "暂未发现对方，可尝试发送"
	}
	var body: some View {
		NavigationStack {
			VStack(spacing: 0) {
				HStack(spacing: 12) {
					avatar(url: currentPeer.avatarUrl, name: displayName, size: 44)
					VStack(alignment: .leading, spacing: 4) { Text(displayName).font(.headline).lineLimit(1); Label(statusText, systemImage: viewModel.chatState == .ready ? "wifi" : "antenna.radiowaves.left.and.right").font(.caption).foregroundStyle(.secondary).lineLimit(2) }
					Spacer(minLength: 0); Image(systemName: "bubble.left.and.bubble.right.fill").font(.title3).foregroundStyle(Color.accentColor.opacity(0.65)).accessibilityHidden(true)
				}.padding(.horizontal, 20).padding(.vertical, 14).background(Color(.secondarySystemGroupedBackground)).overlay(alignment: .bottom) { Divider().opacity(0.5) }
				transcript
				if let feedback = viewModel.feedback {
					HStack(alignment: .top, spacing: 10) {
						Image(systemName: "info.circle").foregroundStyle(Color.accentColor); Text(feedback).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
						Button { viewModel.feedback = nil } label: { Image(systemName: "xmark").frame(width: 28, height: 28) }.accessibilityLabel("关闭提示")
					}.foregroundStyle(.secondary).padding(12).background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14)).padding(.horizontal, 16).padding(.bottom, 10)
				}
			}.background(Color(.systemGroupedBackground)).safeAreaInset(edge: .bottom, spacing: 0) { composer }.quickLookPreview($ui.previewURL).navigationTitle("附近聊天").navigationBarTitleDisplayMode(.inline)
			.toolbar { ToolbarItem(placement: .topBarLeading) { Button("关闭", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly).accessibilityIdentifier("radarChat.close") } }
			.fileImporter(isPresented: $ui.showFiles, allowedContentTypes: [.item]) { res in
				guard ui.isVisible else { return }
				if case .success(let url) = res, canSend { beginSending(); viewModel.sendFile(url, to: peer) { _ in ui.sending = false } }
				else if case .failure(let err) = res, (err as? CocoaError)?.code != .userCancelled { viewModel.feedback = err.localizedDescription }
			}
			.sheet(isPresented: $ui.showCamera) { RadarCameraPicker { img in ui.showCamera = false; if let img, canSend { sendImage { try await Task.detached(priority: .userInitiated) { guard let d = img.jpegData(compressionQuality: 0.92) else { throw ChatImageError.unreadable }; return try Self.encodeImage(d) }.value } } }.ignoresSafeArea() }
			.onChange(of: ui.photo) { _, item in
				guard let item else { return }; guard canSend else { ui.photo = nil; return }
				sendImage({ guard let d = try await item.loadTransferable(type: Data.self), d.count <= RadarChatWire.maxFile else { throw ChatImageError.unreadable }; try Task.checkCancellation(); return try await Task.detached(priority: .userInitiated) { try Self.encodeImage(d) }.value }, cleanup: { ui.photo = nil })
			}
			.onChange(of: inputFocused) { _, f in if f { ui.showAttachments = false; ui.showStickers = false } }
			.onChange(of: audio.isRecording) { _, r in if r { inputFocused = false; ui.showAttachments = false; ui.showStickers = false } }
			.task(id: ui.stickerReload) { await loadStickers() }
			.onAppear { ui.isVisible = true; audio.onError = { viewModel.feedback = $0 }; audio.onRecordingReady = { d, s in guard ui.isVisible else { return }; ui.pendingVoice = (d, s); sendRecordedVoice() } }
			.onDisappear { ui.isVisible = false; ui.mediaTask?.cancel(); ui.mediaTask = nil; audio.cleanup() }
		}
	}
	private var transcript: some View {
		GeometryReader { geo in
			ScrollViewReader { proxy in
				ScrollView {
					LazyVStack(spacing: 18) {
						if messages.isEmpty {
							VStack(spacing: 14) {
								Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 36, weight: .light)).foregroundStyle(Color.accentColor).frame(width: 80, height: 80).background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 28))
								Text("从一句你好开始").font(.title3.weight(.semibold))
								Text("发送文字、照片或一段语音\n让附近的相遇多一点交流").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(4)
								Text("聊天记录保存在本机").font(.caption2).foregroundStyle(.tertiary).padding(.top, 5)
							}.padding(20).frame(maxWidth: .infinity).frame(minHeight: max(160, geo.size.height - 60))
						}
						ForEach(Array(messages.enumerated()), id: \.element.id) { idx, msg in
							if idx == 0 || msg.at.timeIntervalSince(messages[idx - 1].at) > 300 { Text(msg.at, format: .dateTime.month().day().hour().minute()).font(.caption2.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.vertical, 5).background(Color(.tertiarySystemFill), in: Capsule()).padding(.top, 6) }
							bubble(msg).id(msg.id)
						}
						Color.clear.frame(height: 1).id("chat-bottom")
					}.padding(.horizontal, 16).padding(.vertical, 20).frame(maxWidth: 720).frame(maxWidth: .infinity)
					.background { GeometryReader { c in Color.clear.preference(key: ChatBottomPreference.self, value: c.frame(in: .named("chat-transcript")).maxY) } }
				}.coordinateSpace(name: "chat-transcript").scrollDismissesKeyboard(.interactively)
				.onPreferenceChange(ChatBottomPreference.self) { b in guard b.isFinite else { return }; ui.isNearBottom = b <= geo.size.height + 90; if ui.isNearBottom { ui.unreadCount = 0 } }
				.task { await Task.yield(); proxy.scrollTo("chat-bottom", anchor: .bottom) }
				.onChange(of: messages.count) { prev, cur in guard cur > prev else { return }; if ui.isNearBottom || messages.last?.mine == true { scrollToBottom(proxy) } else { ui.unreadCount += cur - prev } }
				.onChange(of: geo.size.height) { _, _ in if ui.isNearBottom { scrollToBottom(proxy) } }
				.onChange(of: inputFocused) { _, f in if f { scrollToBottom(proxy) } }
				.overlay(alignment: .bottom) {
					if ui.unreadCount > 0 && !ui.isNearBottom {
						Button { scrollToBottom(proxy) } label: { Label("\(ui.unreadCount) 条新消息", systemImage: "arrow.down").font(.subheadline.weight(.semibold)).padding(.horizontal, 16).padding(.vertical, 11).background(.regularMaterial, in: Capsule()).shadow(color: .black.opacity(0.08), radius: 10, y: 3) }.padding(.bottom, 12)
					}
				}
			}
		}
	}
	private var composer: some View {
		let canSendText = canSend && textLength > 0 && textLength <= 200
		return VStack(spacing: 12) {
			if audio.isRecording {
				HStack(spacing: 12) {
					Image(systemName: "waveform").foregroundStyle(.red)
					VStack(alignment: .leading, spacing: 3) { Text("正在录音 \(Int(audio.recordingDuration)) 秒").font(.subheadline.weight(.medium)).monospacedDigit(); Text("最长 4 分钟，结束后发送").font(.caption2).foregroundStyle(.secondary) }
					Spacer(minLength: 0); Button("取消") { audio.cancelRecording() }.font(.subheadline)
					Button { audio.stopRecording() } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 30)) }.accessibilityLabel("结束录音并发送")
				}.padding(12).background(Color.red.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
			}
			if let v = ui.pendingVoice, !ui.sending {
				HStack(spacing: 12) { Label("语音已保留 · \(v.seconds) 秒", systemImage: "waveform").font(.caption).frame(maxWidth: .infinity, alignment: .leading); Button("丢弃") { ui.pendingVoice = nil }; Button("重试") { sendRecordedVoice() }.disabled(!canSend) }
					.font(.subheadline).padding(12).background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
			}
			if ui.showStickers { stickerTray }
			if ui.showAttachments {
				let buttons = HStack(spacing: 18) {
					Button { ui.showAttachments = false; ui.showStickers = true } label: { attachmentLabel("表情", "face.smiling", .orange) }
					PhotosPicker(selection: $ui.photo, matching: .images) { attachmentLabel("照片", "photo", .blue) }
					Button { ui.showFiles = true } label: { attachmentLabel("文件", "folder", .indigo) }
					if UIImagePickerController.isSourceTypeAvailable(.camera) { Button(action: beginCameraCapture) { attachmentLabel("拍照", "camera", .teal) } }
					Button { viewModel.feedback = nil; audio.startRecording() } label: { attachmentLabel(audio.isRequestingPermission ? "授权中" : "语音", "mic", .pink) }.disabled(ui.pendingVoice != nil)
				}.disabled(!canSend)
				ViewThatFits(in: .horizontal) { buttons; ScrollView(.horizontal, showsIndicators: false) { buttons } }.padding(.vertical, 6)
			}
			HStack(alignment: .bottom, spacing: 10) {
				Button { inputFocused = false; ui.showStickers = false; withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { ui.showAttachments.toggle() } } label: { Image(systemName: ui.showAttachments ? "xmark.circle.fill" : "plus.circle.fill").font(.system(size: 27)).foregroundStyle(.secondary).frame(width: 44, height: 44) }
					.disabled(audio.isRecording || audio.isRequestingPermission || ui.sending).accessibilityLabel(ui.showAttachments ? "收起附件" : "添加附件")
				TextField("发条消息…", text: $ui.input, axis: .vertical).font(.body).lineLimit(1...5).focused($inputFocused).submitLabel(.send).onSubmit(sendText).padding(.horizontal, 14).padding(.vertical, 11).background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 21)).disabled(audio.isRecording).accessibilityIdentifier("radarChat.input")
				Button(action: sendText) { ZStack { Circle().fill(canSendText ? Color.accentColor : Color.secondary.opacity(0.16)); if ui.sending { ProgressView().tint(.secondary) } else { Image(systemName: "arrow.up").font(.system(size: 18, weight: .bold)).foregroundStyle(canSendText ? Color.white : Color.secondary) } }.frame(width: 44, height: 44) }
					.disabled(!canSendText).accessibilityLabel(ui.sending ? "正在发送" : "发送消息").accessibilityIdentifier("radarChat.send")
			}
			if ui.sending || textLength > 0 { HStack { if ui.sending { Text("正在发送，请稍候…") } else if textLength > 200 { Text("消息过长，请分段发送") }; Spacer(); if textLength > 0 { Text("\(textLength) / 200").monospacedDigit() } }.font(.caption2).foregroundStyle(textLength > 200 ? Color.orange : Color.secondary).padding(.horizontal, 8) }
		}.buttonStyle(.plain).padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 10).frame(maxWidth: 740).frame(maxWidth: .infinity).background(.regularMaterial).overlay(alignment: .top) { Divider().opacity(0.4) }
	}
	private var stickerTray: some View {
		VStack(spacing: 10) {
			HStack { Text("表情").font(.subheadline.weight(.semibold)); Spacer(); Button { ui.showStickers = false } label: { Image(systemName: "xmark").frame(width: 32, height: 32) }.accessibilityLabel("收起表情") }
			if ui.stickers.isEmpty {
				VStack(spacing: 8) { if ui.loadingStickers { ProgressView("正在加载表情…") } else { Text(ui.stickerLoadFailed ? "表情暂时加载失败" : "暂无表情").font(.subheadline).foregroundStyle(.secondary); Button("重新加载") { ui.stickerReload += 1 }.font(.subheadline.weight(.medium)) } }.frame(maxWidth: .infinity).frame(height: 112)
			} else {
				ScrollView { LazyVGrid(columns: [GridItem(.adaptive(minimum: 62), spacing: 10)], spacing: 10) { ForEach(ui.stickers) { item in Button { send("[emo:\(item.pid)]") } label: { WebImage(url: item.displayImageURL) { $0.resizable().scaledToFit() } placeholder: { Image(systemName: "face.smiling").foregroundStyle(.tertiary) }.frame(height: 64).frame(maxWidth: .infinity) }.accessibilityLabel(item.title.isEmpty ? "表情" : item.title) } } }.frame(height: 170).disabled(!canSend)
			}
		}.padding(.horizontal, 8)
	}
	private func attachmentLabel(_ title: String, _ icon: String, _ color: Color) -> some View {
		VStack(spacing: 7) { Image(systemName: icon).font(.system(size: 21, weight: .medium)).foregroundStyle(color).frame(width: 48, height: 48).background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 16)); Text(title).font(.caption).foregroundStyle(.secondary) }.frame(minWidth: 48).accessibilityElement(children: .combine)
	}
	private func avatar(url: String, name: String, size: CGFloat = 30) -> some View {
		WebImage(url: URL(string: url)) { $0.resizable().scaledToFill() } placeholder: { Text(String(name.prefix(1)).isEmpty ? "友" : String(name.prefix(1))).font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(Color.accentColor).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.accentColor.opacity(0.1)) }
			.frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.36)).accessibilityHidden(true)
	}
	private func bubble(_ msg: ChatMessage) -> some View {
		let parts = RadarMedia.parts(msg.text), fg: Color = msg.mine ? .white : .primary
		return HStack(alignment: .bottom, spacing: 8) {
			if msg.mine { Spacer(minLength: 44) } else { avatar(url: currentPeer.avatarUrl, name: msg.fromName) }
			VStack(alignment: msg.mine ? .trailing : .leading, spacing: 6) {
				Group {
					if let parts {
						if parts[0] == "emo" {
							if let s = ui.stickers.first(where: { $0.pid == parts[1] }) { WebImage(url: s.displayImageURL) { $0.resizable().scaledToFit() } placeholder: { ProgressView() }.frame(width: 136, height: 136).accessibilityLabel(s.title.isEmpty ? "表情" : s.title) }
							else { Label("表情暂不可用", systemImage: "face.smiling").font(.subheadline) }
						} else if let url = RadarMedia.local(parts[1]) {
							switch parts[0] {
							case "img": Button { audio.stopAll(); ui.previewURL = url } label: { WebImage(url: url).resizable().scaledToFit().frame(maxWidth: 210, maxHeight: 230).clipShape(RoundedRectangle(cornerRadius: 10)) }.accessibilityLabel("查看照片")
							case "voice":
								let playing = audio.playingMessageID == msg.id, secs = parts.count > 2 ? Int(parts[2]) ?? 0 : 0
								Button { audio.togglePlayback(url: url, id: msg.id) } label: {
									HStack(spacing: 12) {
										Image(systemName: playing ? "stop.circle.fill" : "play.circle.fill").font(.system(size: 29))
										VStack(alignment: .leading, spacing: 7) { HStack(spacing: 3) { ForEach(0..<18, id: \.self) { i in Capsule().fill(fg.opacity(!playing || Double(i) / 18 < audio.playbackProgress ? 0.9 : 0.3)).frame(width: 3, height: CGFloat([8, 14, 20, 11, 24, 16][i % 6])) } }; Text(playing ? "正在播放 · \(secs) 秒" : "\(secs) 秒语音").font(.caption) }
									}.frame(minWidth: 148, alignment: .leading)
								}.accessibilityLabel(playing ? "停止播放语音" : "播放 \(secs) 秒语音")
							default:
								let name = parts.count > 2 ? Data(base64Encoded: parts[2]).flatMap { String(data: $0, encoding: .utf8) } ?? "文件" : "文件"
								Button { audio.stopAll(); ui.previewURL = url } label: {
									HStack(spacing: 12) { Image(systemName: "doc.fill").font(.system(size: 25)).frame(width: 43, height: 48).background(fg.opacity(0.1), in: RoundedRectangle(cornerRadius: 12)); VStack(alignment: .leading, spacing: 5) { Text(name).font(.subheadline.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading); Text("轻点预览文件").font(.caption2).opacity(0.7) }; Image(systemName: "chevron.right").font(.caption2).opacity(0.6) }.frame(maxWidth: 230, alignment: .leading)
								}.accessibilityLabel("预览文件：\(name)")
							}
						} else { Label("附件已失效", systemImage: "exclamationmark.circle").font(.subheadline) }
					} else { Text(msg.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
				}.font(.body).foregroundStyle(fg).padding(12).background(msg.mine ? Color.accentColor : Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 19))
				HStack(spacing: 5) { if !msg.mine && !msg.fromName.isEmpty { Text(msg.fromName).lineLimit(1) }; Text(msg.at, format: .dateTime.hour().minute()); if msg.mine { Image(systemName: "checkmark").accessibilityLabel("已发出") } }.font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 4)
			}.frame(maxWidth: 460, alignment: msg.mine ? .trailing : .leading)
			if !msg.mine { Spacer(minLength: 44) }
		}.buttonStyle(.plain).disabled(audio.isRecording || audio.isRequestingPermission).contextMenu { if parts == nil { Button("复制文字", systemImage: "doc.on.doc") { UIPasteboard.general.string = msg.text } } }
	}
	private func scrollToBottom(_ proxy: ScrollViewProxy) { ui.unreadCount = 0; withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo("chat-bottom", anchor: .bottom) } }
	private func beginSending() { ui.sending = true; viewModel.feedback = nil; ui.showAttachments = false }
	private func send(_ text: String, onSuccess: (() -> Void)? = nil) { guard canSend, ui.isVisible else { return }; beginSending(); viewModel.sendMessage(text, to: peer) { ok in ui.sending = false; if ok { onSuccess?() } } }
	private func sendText() { let text = ui.input.trimmingCharacters(in: .whitespacesAndNewlines); guard !text.isEmpty, text.utf16.count <= 200 else { return }; send(text) { if ui.input.trimmingCharacters(in: .whitespacesAndNewlines) == text { ui.input = "" } } }
	private func sendRecordedVoice() { guard let v = ui.pendingVoice else { return }; guard canSend else { viewModel.feedback = "暂时无法发送，录音已保留，可在连接恢复后重试。"; return }; send("[voice:\(v.data.base64EncodedString()):\(v.seconds)]") { ui.pendingVoice = nil } }
	private func sendImage(_ work: @escaping () async throws -> String, cleanup: (() -> Void)? = nil) {
		beginSending(); ui.mediaTask?.cancel()
		ui.mediaTask = Task { @MainActor in
			defer { cleanup?() }
			do { let payload = try await work(); try Task.checkCancellation(); guard ui.isVisible else { ui.sending = false; return }; viewModel.sendMessage(payload, to: peer) { _ in ui.sending = false } }
			catch { ui.sending = false; if !Task.isCancelled && ui.isVisible { viewModel.feedback = error.localizedDescription } }
		}
	}
	private func beginCameraCapture() {
		guard canSend else { return }; ui.requestingCamera = true; ui.mediaTask?.cancel()
		ui.mediaTask = Task { @MainActor in let allowed = await AVCaptureDevice.requestAccess(for: .video); ui.requestingCamera = false; guard !Task.isCancelled, ui.isVisible, canSend else { return }; if allowed { ui.showCamera = true } else { viewModel.feedback = "请在系统设置中允许相机访问，也可以从相册选择照片。" } }
	}
	private func loadStickers() async {
		let filter: ([WallpaperItem]) -> [WallpaperItem] = { var seen = Set<String>(); return $0.filter { !$0.pid.isEmpty && !$0.pid.contains(where: { ":|\r\n[]".contains($0) }) && seen.insert($0.pid).inserted } }
		let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("radar-stickers.json")
		if ui.stickers.isEmpty, let d = try? Data(contentsOf: cache), let items = try? JSONDecoder().decode([WallpaperItem].self, from: d) { ui.stickers = filter(items) }
		ui.loadingStickers = true; ui.stickerLoadFailed = false; defer { ui.loadingStickers = false }
		do {
			let request = try ContentEndpoints.requireCurrent().request(for: .galleryEmojis)
			let (d, res) = try await URLSession.shared.data(for: request); guard let http = res as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
			let items = try JSONDecoder().decode([WallpaperItem].self, from: d); try Task.checkCancellation(); ui.stickers = filter(items); try? d.write(to: cache, options: .atomic)
		} catch { if !Task.isCancelled { ui.stickerLoadFailed = true } }
	}
	nonisolated private static func encodeImage(_ data: Data) throws -> String {
		guard let src = CGImageSourceCreateWithData(data as CFData, nil), let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1280, kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { throw ChatImageError.unreadable }
		let img = UIImage(cgImage: thumb); for q in [0.72, 0.5, 0.35] { if let d = img.jpegData(compressionQuality: q), d.count <= 1_100_000 { return "[img:\(d.base64EncodedString())]" } }; throw ChatImageError.unreadable
	}
}
private struct ChatBottomPreference: PreferenceKey { static var defaultValue: CGFloat = .infinity; static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() } }
private enum ChatImageError: LocalizedError { case unreadable; var errorDescription: String? { "无法处理这张照片，请换一张或通过文件发送。" } }
private struct RadarCameraPicker: UIViewControllerRepresentable {
	let completion: (UIImage?) -> Void
	func makeCoordinator() -> Coordinator { Coordinator(completion) }; func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
	func makeUIViewController(context: Context) -> UIImagePickerController { let p = UIImagePickerController(); p.sourceType = .camera; p.delegate = context.coordinator; return p }
	final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
		let done: (UIImage?) -> Void; init(_ done: @escaping (UIImage?) -> Void) { self.done = done }
		func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
		func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) { done(info[.originalImage] as? UIImage) }
	}
}
