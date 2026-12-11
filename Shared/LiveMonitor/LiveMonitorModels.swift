import Foundation

enum LiveMonitorConstants {
    static let appGroupIdentifier = "group.com.Maverick-Charmer.MGAide-Next", widgetKind = "MGAideLiveWidget"
    static let refreshInterval: TimeInterval = 30 * 60, staleInterval: TimeInterval = 60 * 60
    static let configurationURL = URL(string: "mgaide://live-monitor")!
}

struct LiveMonitorConfiguration: Codable, Equatable, Sendable {
    var uid: Int64 = 11073, isEnabled = false, revision = UUID()
    static func validatedUID(_ text: String) throws -> Int64 {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }), let uid = Int64(value), uid > 0 else { throw LiveMonitorError.invalidUID }
        return uid
    }
}

enum LiveRoomStatus: Int, Codable, Sendable {
    case offline = 0, live = 1, replay = 2, unknown = -1
    var title: String { display.0 }; var systemImage: String { display.1 }
    private var display: (String, String) {
        switch self {
        case .offline: ("未开播", "moon.zzz.fill")
        case .live: ("直播中", "dot.radiowaves.left.and.right")
        case .replay: ("轮播中", "repeat")
        case .unknown: ("状态未知", "questionmark.circle")
        }
    }
}

struct LiveRoomSnapshot: Codable, Equatable, Sendable {
    let uid, roomID: Int64; let status: LiveRoomStatus; let title: String?; let fetchedAt: Date
    var roomURL: URL { URL(string: "https://live.bilibili.com/\(roomID)")! }; var widgetURL: URL { URL(string: "mgaide://live-monitor?room_id=\(roomID)")! }
    func isStale(at date: Date) -> Bool { date.timeIntervalSince(fetchedAt) >= LiveMonitorConstants.staleInterval }
}

struct LiveMonitorState: Codable, Equatable, Sendable {
    var configuration = LiveMonitorConfiguration(), snapshot: LiveRoomSnapshot?, lastAttemptAt: Date?, errorMessage: String?
    var visibleSnapshot: LiveRoomSnapshot? { snapshot?.uid == configuration.uid ? snapshot : nil }
    var widgetURL: URL { configuration.isEnabled ? (visibleSnapshot?.widgetURL ?? LiveMonitorConstants.configurationURL) : LiveMonitorConstants.configurationURL }
    func headline(at date: Date) -> String {
        guard configuration.isEnabled else { return "监测已关闭" }
        guard let snapshot = visibleSnapshot else { return errorMessage == nil ? "等待更新" : "获取失败" }
        return (errorMessage != nil || snapshot.isStale(at: date)) ? "上次\(snapshot.status.title)" : snapshot.status.title
    }
}

enum LiveMonitorError: LocalizedError, Equatable {
    case invalidUID, sharedContainerUnavailable, invalidResponse, noRoom, httpStatus(Int), apiCode(Int)
    var errorDescription: String? {
        switch self {
        case .invalidUID: "请输入有效的 B 站 UID（正整数）。"
        case .sharedContainerUnavailable: "小组件共享设置不可用，请检查应用是否完整安装。"
        case .invalidResponse: "直播平台返回的数据无法识别，请稍后重试。"
        case .noRoom: "这个 UID 尚未开通直播间。"
        case .httpStatus(let s): "直播平台暂时无法访问（HTTP \(s)）。"
        case .apiCode(let c): "直播平台暂时无法提供状态（\(c)）。"
        }
    }
}
