import Combine
import Foundation

@MainActor
final class FeedbackViewModel: ObservableObject {
    static let categories = ["功能异常", "播放问题", "界面问题", "功能建议", "其他"]
    static let titleLimit = 80, descriptionLimit = 5_000, contactLimit = 200, attachmentLimit = 5, attachmentByteLimit = 2 * 1024 * 1024

    @Published var draft = FeedbackDraft() { didSet { if !isRestoring { scheduleSave() } } }
    @Published private(set) var identity: FeedbackIdentity?; @Published private(set) var tickets: [FeedbackTicket] = []
    @Published private(set) var isLoading = false; @Published private(set) var isSubmitting = false; @Published private(set) var isLoadingDraft = false
    @Published var loadError: String?; @Published var submissionError: String?
    @Published private(set) var persistenceError: String?; @Published private(set) var submittedTicket: FeedbackTicket?

    private let store: any FeedbackDraftStoreProtocol
    private var saveTask: Task<Void, Never>?, isRestoring = false, generation = UUID(), ticketsRevision = UUID()
    init(store: any FeedbackDraftStoreProtocol = FeedbackDraftStore.shared) { self.store = store }

    var validationError: String? {
        let title = draft.title.trimmed, desc = draft.description.trimmed
        if title.isEmpty { return "请填写反馈标题。" }
        if title.count > Self.titleLimit { return "标题最多 \(Self.titleLimit) 个字。" }
        if desc.isEmpty { return "请描述遇到的问题或建议。" }
        if desc.count > Self.descriptionLimit { return "详细描述最多 \(Self.descriptionLimit) 个字。" }
        if draft.contact.count > Self.contactLimit { return "联系方式最多 \(Self.contactLimit) 个字。" }
        if !Self.categories.contains(draft.category) { return "请选择反馈类型。" }
        if draft.attachments.count > Self.attachmentLimit { return "最多添加 \(Self.attachmentLimit) 张截图。" }
        return draft.attachments.contains { $0.data.isEmpty || $0.data.count > Self.attachmentByteLimit } ? "每张截图需要小于 2 MB。" : nil
    }

    func selectIdentity(_ newIdentity: FeedbackIdentity) async {
        guard identity?.uid != newIdentity.uid else { identity = newIdentity; return }
        saveTask?.cancel()
        let prevIdentity = identity, prevDraft = draft, shouldSavePrev = !isLoadingDraft, token = UUID()
        generation = token; ticketsRevision = UUID(); identity = newIdentity
        isLoadingDraft = true; isLoading = false; isSubmitting = false
        tickets = []; loadError = nil; submissionError = nil; persistenceError = nil; submittedTicket = nil
        restore(FeedbackDraft())
        if shouldSavePrev, let prevIdentity {
            do { try await store.save(prevDraft, uid: prevIdentity.uid) }
            catch { if generation == token { persistenceError = "上一个身份的草稿保存失败：\(error.localizedDescription)" } }
        }
        guard generation == token else { return }
        do { let restored = try await store.load(uid: newIdentity.uid); guard generation == token else { return }; restore(restored ?? FeedbackDraft()) }
        catch { guard generation == token else { return }; persistenceError = "无法读取本地草稿：\(error.localizedDescription)" }
        if generation == token { isLoadingDraft = false }
    }

    func reload(using service: any FeedbackServiceProtocol) async {
        guard let identity, !isLoading, service.isConfigured else { return }
        let token = generation, revision = ticketsRevision
        isLoading = true; loadError = nil; defer { if generation == token { isLoading = false } }
        do {
            let result = try await service.fetchFeedback(uid: identity.uid)
            guard generation == token, ticketsRevision == revision else { return }
            tickets = result.filter { $0.identity.uid == identity.uid }.sorted { $0.createdAt > $1.createdAt }
        } catch is CancellationError {}
        catch { if generation == token, ticketsRevision == revision { loadError = error.localizedDescription } }
    }

    @discardableResult
    func submit(using service: any FeedbackServiceProtocol) async -> Bool {
        guard let identity, !isSubmitting, !isLoadingDraft else { return false }
        if let validationError { submissionError = validationError; return false }
        guard service.isConfigured else { submissionError = "反馈服务暂未配置。可以继续编辑草稿，配置后再提交。"; return false }
        if draft.submissionIdentity == nil { draft.submissionIdentity = identity }
        saveTask?.cancel()
        let pending = draft, token = generation
        isSubmitting = true; submissionError = nil; var savedToDisk = false
        defer { if generation == token { isSubmitting = false } }
        do {
            try await store.save(pending, uid: identity.uid); savedToDisk = true
            let submission = FeedbackSubmission(id: pending.id, createdAt: pending.createdAt,
                identity: pending.submissionIdentity ?? identity, title: pending.title.trimmed,
                description: pending.description.trimmed, category: pending.category,
                contact: pending.contact.trimmed, attachments: pending.attachments, diagnostics: pending.diagnostics)
            DiagnosticLogger.shared.record(.feedbackStarted)
            let ticket = try await service.submit(submission)
            DiagnosticLogger.shared.record(.feedbackSucceeded)
            var cleanupWarning: String?
            do { try await store.remove(uid: identity.uid, matching: pending.id) }
            catch { cleanupWarning = "反馈已提交，但本地旧草稿未能清理：\(error.localizedDescription)" }
            guard generation == token else { return false }
            restore(FeedbackDraft()); ticketsRevision = UUID(); persistenceError = cleanupWarning; submittedTicket = ticket
            tickets.removeAll { $0.id == ticket.id }; tickets.insert(ticket, at: 0)
            return true
        } catch {
            guard generation == token else { return false }
            DiagnosticLogger.shared.record(.feedbackFailed, level: .error, metadata: .init(error: error))
            submissionError = (savedToDisk ? "提交失败，草稿和附件已保留。" : "无法保存草稿，尚未上传。请保留此页面后重试。") + error.localizedDescription
            return false
        }
    }

    func persistNow() async { saveTask?.cancel(); guard let identity, !isLoadingDraft else { return }; await persist(draft, uid: identity.uid, token: generation) }
    func addAttachments(_ attachments: [FeedbackAttachment]) { draft.attachments.append(contentsOf: attachments.prefix(max(0, Self.attachmentLimit - draft.attachments.count))) }
    func editAsNewFeedback() { guard !isSubmitting else { return }; draft.id = UUID(); draft.createdAt = .now; draft.submissionIdentity = nil; submissionError = nil }
    private func restore(_ saved: FeedbackDraft) { isRestoring = true; draft = saved; isRestoring = false }
    private func scheduleSave() {
        saveTask?.cancel(); guard let identity, !isLoadingDraft else { return }
        var saved = draft; saved.updatedAt = .now; let token = generation
        saveTask = Task { [weak self] in
            if (try? await Task.sleep(for: .milliseconds(400))) != nil { await self?.persist(saved, uid: identity.uid, token: token) }
        }
    }
    private func persist(_ saved: FeedbackDraft, uid: String, token: UUID) async {
        do { try await store.save(saved, uid: uid); if generation == token { persistenceError = nil } }
        catch { if generation == token { persistenceError = "无法保存本地草稿：\(error.localizedDescription)" } }
    }
}

@MainActor
final class FeedbackDetailViewModel: ObservableObject {
    @Published private(set) var replies: [FeedbackReply] = []; @Published private(set) var refreshedTicket: FeedbackTicket?
    @Published private(set) var isLoading = false; @Published private(set) var isSending = false
    @Published var replyText = ""; @Published var error: String?; private var pendingReply: FeedbackReply?

    func load(ticket: FeedbackTicket, using service: any FeedbackServiceProtocol) async {
        guard !isLoading, !isSending else { return }
        isLoading = true; error = nil; defer { isLoading = false }
        do { replies = try await service.fetchReplies(for: ticket) } catch is CancellationError {} catch { self.error = error.localizedDescription }
        guard !Task.isCancelled else { return }
        do { refreshedTicket = try await service.fetchFeedback(uid: ticket.identity.uid).first { $0.id == ticket.id && $0.identity.uid == ticket.identity.uid } }
        catch is CancellationError {} catch { if self.error == nil { self.error = "状态更新失败：\(error.localizedDescription)" } }
    }

    func send(ticket: FeedbackTicket, using service: any FeedbackServiceProtocol) async {
        let content = replyText.trimmed
        guard !isSending, !isLoading, !content.isEmpty, content.count <= 2_000 else { return }
        let reply = pendingReply?.content == content ? pendingReply! : FeedbackReply(content: content)
        pendingReply = reply; isSending = true; error = nil; defer { isSending = false }
        do { replies = try await service.sendReply(reply, to: ticket); replyText = ""; pendingReply = nil }
        catch { DiagnosticLogger.shared.record(.feedbackReplyFailed, level: .error, metadata: .init(error: error)); self.error = "回复未确认发送，请重试。\(error.localizedDescription)" }
    }
}
private extension String { var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) } }
