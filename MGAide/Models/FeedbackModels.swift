import Foundation

struct FeedbackIdentity: Codable, Equatable { var uid: String; var username = ""; var avatarURL = "" }
struct FeedbackAttachment: Codable, Identifiable, Equatable { var id = UUID(); var data: Data; var fileName: String; var mimeType = "image/jpeg" }

/// Persist this value before uploading. Its folder stays unchanged on every retry.
struct FeedbackSubmission: Codable, Identifiable, Equatable {
    var id = UUID(); var createdAt = Date(); var identity: FeedbackIdentity
    var title: String; var description: String; var category: String; var contact: String
    var attachments: [FeedbackAttachment] = []; var diagnostics: String?

    private static let folderFormatter: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0); f.dateFormat = "yyyyMMdd_HHmmss"; return f
    }()

    var folderName: String { "feedback_\(Self.folderFormatter.string(from: createdAt))_\(id.uuidString.lowercased())_\(identity.uid)" }
}

struct FeedbackTicket: Codable, Identifiable, Equatable {
    var folderName: String; var number = 0
    var title: String; var description: String; var category: String
    var contact = ""; var status = "待解决"; var createdAt: Date; var identity: FeedbackIdentity
    var images: [String] = []; var appVersion = ""; var deviceModel = ""; var osVersion = ""
    var id: String { folderName }
}

struct FeedbackReply: Codable, Identifiable, Equatable {
    var id = UUID().uuidString.lowercased(); var role = "user"; var content: String; var timestamp = Date()
}

enum FeedbackServiceError: LocalizedError, Equatable {
    case notConfigured, invalidInput(String), invalidResponse, httpStatus(Int), conflict, missingETag, unsafePath

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "反馈服务尚未配置，请联系开发者。"
        case .invalidInput(let message): return message
        case .invalidResponse: return "反馈数据格式异常，请稍后重试。"
        case .httpStatus(let code): return "反馈服务请求失败（HTTP \(code)），请稍后重试。"
        case .conflict: return "反馈内容刚刚发生变化，请重试。"
        case .missingETag: return "反馈服务器未提供安全更新所需的版本标记，请联系开发者。"
        case .unsafePath: return "反馈附件或路径无效。"
        }
    }
}
