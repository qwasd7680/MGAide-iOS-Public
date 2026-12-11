import CryptoKit; import Foundation

struct FeedbackDraft: Codable {
    var id = UUID(), createdAt = Date(), updatedAt = Date()
    var title = "", description = "", category = "功能异常", contact = ""
    var attachments: [FeedbackAttachment] = [], diagnostics: String?, submissionIdentity: FeedbackIdentity?
    var isAwaitingRetry: Bool { submissionIdentity != nil }
    var hasContent: Bool { !title.isEmpty || !description.isEmpty || !contact.isEmpty || !attachments.isEmpty || diagnostics != nil }
}

protocol FeedbackDraftStoreProtocol {
    func load(uid: String) async throws -> FeedbackDraft?
    func save(_ draft: FeedbackDraft, uid: String) async throws
    func remove(uid: String, matching id: UUID) async throws
}

actor FeedbackDraftStore: FeedbackDraftStoreProtocol {
    static let shared = FeedbackDraftStore()
    private let directory: URL, maximumFileBytes = 15 * 1024 * 1024
    private var fm: FileManager { .default }
    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("FeedbackDrafts", isDirectory: true)
    }
    func load(uid: String) throws -> FeedbackDraft? {
        let url = fileURL(uid: uid); guard fm.fileExists(atPath: url.path) else { return nil }
        guard ((try fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0) <= maximumFileBytes else { throw DraftError.tooLarge }
        return try JSONDecoder().decode(FeedbackDraft.self, from: Data(contentsOf: url))
    }
    func save(_ draft: FeedbackDraft, uid: String) throws {
        let url = fileURL(uid: uid)
        guard draft.hasContent else { if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }; return }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory, values = URLResourceValues(); values.isExcludedFromBackup = true; try folder.setResourceValues(values)
        let data = try JSONEncoder().encode(draft); guard data.count <= maximumFileBytes else { throw DraftError.tooLarge }
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        try prune(keeping: url)
    }
    func remove(uid: String, matching id: UUID) throws { guard let saved = try load(uid: uid), saved.id == id else { return }; try fm.removeItem(at: fileURL(uid: uid)) }
    private func fileURL(uid: String) -> URL { directory.appendingPathComponent(SHA256.hash(data: Data(uid.utf8)).map { String(format: "%02x", $0) }.joined()).appendingPathExtension("json") }
    private func prune(keeping current: URL) throws {
        let canonical = current.resolvingSymlinksInPath().standardizedFileURL
        let files = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])
            .filter { $0.pathExtension == "json" && $0.resolvingSymlinksInPath().standardizedFileURL != canonical }
            .map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }.map(\.0)
        for file in files.dropFirst(4) { try fm.removeItem(at: file) }
    }
    private enum DraftError: LocalizedError { case tooLarge; var errorDescription: String? { "草稿附件过大，请减少图片后重试。" } }
}

enum FeedbackGuestIdentity {
    static func resolve(defaults: UserDefaults = .standard) -> FeedbackIdentity {
        let key = "mgaide.feedback.guestID"
        let id = defaults.string(forKey: key).flatMap { UUID(uuidString: $0) != nil ? $0 : nil } ?? { let v = UUID().uuidString.lowercased(); defaults.set(v, forKey: key); return v }()
        return FeedbackIdentity(uid: "guest_\(id)", username: "游客")
    }
}
