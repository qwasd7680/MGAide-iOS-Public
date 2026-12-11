import Foundation

protocol LiveMonitorServiceProtocol: Sendable {
    func loadState() async -> LiveMonitorState
    func updateConfiguration(uid: String, isEnabled: Bool) async throws -> LiveMonitorState
    func refresh(force: Bool) async -> LiveMonitorState
}

actor LiveMonitorService: LiveMonitorServiceProtocol {
    private typealias Outcome = (snapshot: LiveRoomSnapshot?, errorMessage: String?, attemptedAt: Date)
    private let store: LiveMonitorStore, client: BiliLiveClientProtocol
    private var inFlight: (id: UUID, revision: UUID, task: Task<Outcome, Never>)?

    init(store: LiveMonitorStore = LiveMonitorStore(), client: BiliLiveClientProtocol = BiliLiveClient()) { self.store = store; self.client = client }
    func loadState() -> LiveMonitorState { do { return try store.load() } catch { return LiveMonitorState(errorMessage: error.localizedDescription) } }

    func updateConfiguration(uid: String, isEnabled: Bool) throws -> LiveMonitorState {
        let state = try store.configure(uid: try LiveMonitorConfiguration.validatedUID(uid), isEnabled: isEnabled)
        if inFlight?.revision != state.configuration.revision { inFlight?.task.cancel(); inFlight = nil }
        return state
    }

    func refresh(force: Bool) async -> LiveMonitorState {
        let state = loadState()
        guard state.configuration.isEnabled else { return state }
        if !force, let attemptedAt = state.lastAttemptAt, (0..<60).contains(Date().timeIntervalSince(attemptedAt)) { return state }
        let configuration = state.configuration
        let flight: (id: UUID, revision: UUID, task: Task<Outcome, Never>)
        if let current = inFlight, current.revision == configuration.revision { flight = current } else {
            let client = client
            flight = (UUID(), configuration.revision, Task<Outcome, Never> {
                let attemptedAt = Date()
                do { return (try await client.fetchStatus(uid: configuration.uid), nil, attemptedAt) }
                catch is CancellationError { return (nil, nil, attemptedAt) }
                catch { return (nil, Self.message(for: error), attemptedAt) }
            })
            inFlight = flight
        }
        let outcome = await flight.task.value
        if inFlight?.id == flight.id { inFlight = nil }
        do { return try store.record(snapshot: outcome.snapshot, errorMessage: outcome.errorMessage, attemptedAt: outcome.attemptedAt, configuration: configuration) }
        catch { var fallback = loadState(); fallback.errorMessage = error.localizedDescription; return fallback }
    }

    private static func message(for error: Error) -> String {
        switch (error as? URLError)?.code {
        case .notConnectedToInternet, .networkConnectionLost: return "网络不可用，保留上次获取的状态。"
        case .timedOut: return "请求超时，请稍后重试。"
        case .some: return "网络请求失败，请稍后重试。"
        case .none: return error.localizedDescription
        }
    }
}
