import ImageIO
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct FeedbackView: View {
	@Query(sort: \UserInfoEntity.updatedAt, order: .reverse) private var users: [UserInfoEntity]
	@State private var legacyDraft: FeedbackDraft?
	private var feedbackUID: String { users.first.map { String($0.uid) } ?? FeedbackGuestIdentity.resolve().uid }

	var body: some View {
		Form {
			Section { NavigationLink { FeedbackDiagnosticsView() } label: { Label("诊断日志与导出", systemImage: "doc.text.magnifyingglass") } }
				footer: { Text("日志保存在本机，可导出到“文件”。") }
			if let draft = legacyDraft, draft.hasContent {
				Section {
					if !draft.title.isEmpty { Text(draft.title).font(.headline) }
					if !draft.description.isEmpty { Text(draft.description) }
					Button("复制草稿文字") { UIPasteboard.general.string = [draft.title, draft.description, draft.contact].filter { !$0.isEmpty }.joined(separator: "\n\n") }
				} header: { Text("之前保存的反馈草稿") }
				  footer: { Text("旧草稿仍保存在本机，可以复制文字。") }
			}
		}
		.themedPageBackground().navigationTitle("问题反馈").navigationBarTitleDisplayMode(.inline)
		.task(id: feedbackUID) { legacyDraft = try? await FeedbackDraftStore.shared.load(uid: feedbackUID) }
	}
}

private struct FeedbackDiagnosticsView: View {
	@State private var enabled = DiagnosticLogger.shared.isEnabled
	@State private var snapshot: DiagnosticSnapshot?
	@State private var showsPreview = false
	@State private var showsExporter = false
	@State private var exportDocument: DiagnosticLogDocument?
	@State private var isBusy = false
	@State private var error: String?

	var body: some View {
		Form {
			Section {
				Toggle("记录本地诊断日志", isOn: $enabled).onChange(of: enabled) { _, value in DiagnosticLogger.shared.setEnabled(value) }
			} footer: { Text("记录启动、网络请求结果、音频播放、下载、歌词和蓝牙运行状态。不记录密码、Cookie、消息正文、名片内容或完整网址。关闭后停止收集，已有日志可手动清空。") }
			Section {
				if let snapshot {
					LabeledContent("本地日志", value: "\(snapshot.entryCount) 条 · \(ByteCountFormatter.string(fromByteCount: Int64(snapshot.byteCount), countStyle: .file))")
					if !snapshot.persistenceAvailable { Text("当前日志仅保留在内存中，退出应用后可能丢失。").font(.footnote).foregroundStyle(.secondary) }
				}
				Button("预览日志") { Task { await refresh(); showsPreview = true } }
				Button("导出日志文件") { Task { await refresh(); guard let snapshot else { return }; exportDocument = DiagnosticLogDocument(text: snapshot.text); showsExporter = true } }
				Button("清空本地日志", role: .destructive) {
					Task {
						isBusy = true; defer { isBusy = false }
						do { try await DiagnosticLogger.shared.clear(); snapshot = await DiagnosticLogger.shared.snapshot(); error = nil }
						catch { self.error = "无法清空日志，请重试。" }
					}
				}
				if isBusy { ProgressView() }
				if let error { Text(error).font(.footnote).foregroundStyle(.red) }
			} footer: { Text("最多保留最近 7 天、500 条、512 KB。日志不会自动发送；导出前可预览内容。") }
			.disabled(isBusy)
		}
		.themedPageBackground().navigationTitle("诊断日志").navigationBarTitleDisplayMode(.inline).task { await refresh() }
		.sheet(isPresented: $showsPreview) {
			NavigationStack {
				ScrollView {
					Text(snapshot?.text ?? "暂无日志").font(.system(.caption, design: .monospaced))
						.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding()
				}
				.themedPageBackground().navigationTitle("日志预览").navigationBarTitleDisplayMode(.inline)
				.toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showsPreview = false } } }
			}
		}
		.fileExporter(isPresented: $showsExporter, document: exportDocument, contentType: .plainText, defaultFilename: "MGAide-diagnostics") { if case .failure = $0 { error = "日志导出失败，请重试。" } }
	}
	private func refresh() async { isBusy = true; snapshot = await DiagnosticLogger.shared.snapshot(); isBusy = false }
}

private struct DiagnosticLogDocument: FileDocument {
	static var readableContentTypes: [UTType] { [.plainText] }
	var text: String
	init(text: String) { self.text = text }
	init(configuration: ReadConfiguration) throws {
		guard let data = configuration.file.regularFileContents, let text = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadCorruptFile) }
		self.text = text
	}
	func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}

enum FeedbackImageError: Error { case unreadable, tooLarge }
enum FeedbackImageProcessor {
	static func makeAttachment(from data: Data) throws -> FeedbackAttachment {
		guard data.count <= 30 * 1024 * 1024 else { throw FeedbackImageError.tooLarge }
		guard let source = CGImageSourceCreateWithData(data as CFData, nil),
			  let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
				kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
				kCGImageSourceThumbnailMaxPixelSize: 1_600, kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { throw FeedbackImageError.unreadable }
		for quality in [0.85, 0.65, 0.45, 0.25] {
			let output = NSMutableData()
			guard let dest = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { throw FeedbackImageError.unreadable }
			CGImageDestinationAddImage(dest, thumb, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
			guard CGImageDestinationFinalize(dest) else { throw FeedbackImageError.unreadable }
			if output.length <= 2 * 1024 * 1024 { return FeedbackAttachment(data: output as Data, fileName: "screenshot_\(UUID().uuidString.lowercased()).jpg") }
		}
		throw FeedbackImageError.tooLarge
	}
}
