import Darwin
import Foundation

final class LiveMonitorStore: @unchecked Sendable {
    private let directoryURL: URL?, lock = NSLock()
    init(directoryURL: URL? = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: LiveMonitorConstants.appGroupIdentifier)) {
        self.directoryURL = directoryURL?.appendingPathComponent("LiveMonitor", isDirectory: true)
    }
    func load() throws -> LiveMonitorState { try withLockedState(sharedLock: true) { ($0, false) } }
    func configure(uid: Int64, isEnabled: Bool) throws -> LiveMonitorState {
        try withLockedState { state in
            guard state.configuration.uid != uid || state.configuration.isEnabled != isEnabled else { return (state, false) }
            if state.configuration.uid != uid { state.snapshot = nil; state.lastAttemptAt = nil }
            state.errorMessage = nil; state.configuration = LiveMonitorConfiguration(uid: uid, isEnabled: isEnabled)
            return (state, true)
        }
    }
    func record(snapshot: LiveRoomSnapshot?, errorMessage: String?, attemptedAt: Date, configuration: LiveMonitorConfiguration) throws -> LiveMonitorState {
        try withLockedState { state in
            guard state.configuration == configuration, configuration.isEnabled,
                  state.lastAttemptAt.map({ attemptedAt >= $0 }) ?? true else { return (state, false) }
            if let snapshot, snapshot.uid == configuration.uid { state.snapshot = snapshot }
            state.lastAttemptAt = attemptedAt; state.errorMessage = errorMessage
            return (state, true)
        }
    }
    private func withLockedState(sharedLock: Bool = false, _ operation: (inout LiveMonitorState) throws -> (LiveMonitorState, Bool)) throws -> LiveMonitorState {
        lock.lock(); defer { lock.unlock() }
        guard let directoryURL else { throw LiveMonitorError.sharedContainerUnavailable }
        let fm = FileManager.default, posixError = { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let fd = open(directoryURL.appendingPathComponent("state.lock").path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw posixError() }; defer { close(fd) }
        while flock(fd, sharedLock ? LOCK_SH : LOCK_EX) != 0 { if errno != EINTR { throw posixError() } }
        defer { flock(fd, LOCK_UN) }
        let stateURL = directoryURL.appendingPathComponent("state.json")
        var state = LiveMonitorState()
        if fm.fileExists(atPath: stateURL.path) {
            let data = try Data(contentsOf: stateURL)
            do { state = try JSONDecoder().decode(LiveMonitorState.self, from: data) } catch is DecodingError {
                try fm.moveItem(at: stateURL, to: directoryURL.appendingPathComponent("state.corrupt-\(UUID().uuidString).json"))
                state = LiveMonitorState(errorMessage: "保存的直播配置无法读取，已保留备份。请重新设置 UID 并启用监测。")
                try JSONEncoder().encode(state).write(to: stateURL, options: .atomic)
            }
        }
        let (result, dirty) = try operation(&state)
        if dirty { try JSONEncoder().encode(state).write(to: stateURL, options: .atomic) }
        return result
    }
}
