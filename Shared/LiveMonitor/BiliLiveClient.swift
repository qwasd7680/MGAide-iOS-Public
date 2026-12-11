import Foundation

protocol BiliLiveClientProtocol: Sendable { func fetchStatus(uid: Int64) async throws -> LiveRoomSnapshot }

struct BiliLiveClient: BiliLiveClientProtocol {
    private let session: URLSession; private let baseURL: URL
    init(session: URLSession? = nil, baseURL: URL = URL(string: "https://api.live.bilibili.com")!) {
        if let session { self.session = session } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 5; cfg.timeoutIntervalForResource = 8
            cfg.requestCachePolicy = .reloadIgnoringLocalCacheData; cfg.httpShouldSetCookies = false
            self.session = URLSession(configuration: cfg)
        }
        self.baseURL = baseURL
    }
    func fetchStatus(uid: Int64) async throws -> LiveRoomSnapshot {
        guard uid > 0 else { throw LiveMonitorError.invalidUID }
        let roomID = (try await get("live_user/v1/Master/info", query: "uid", value: uid) as MasterData).room_id.value
        guard roomID > 0 else { throw LiveMonitorError.noRoom }
        async let roomTask: RoomData = get("room/v1/Room/room_init", query: "id", value: roomID)
        async let infoTask: RoomInfo? = try? get("room/v1/Room/get_info", query: "room_id", value: roomID)
        let (room, info) = (try await roomTask, await infoTask)
        try Task.checkCancellation()
        let title = info?.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        return LiveRoomSnapshot(uid: uid, roomID: roomID, status: LiveRoomStatus(rawValue: Int(room.live_status.value)) ?? .unknown,
                                title: title?.isEmpty == false ? title : nil, fetchedAt: Date())
    }
    private func get<T: Decodable>(_ path: String, query: String, value: Int64) async throws -> T {
        var comps = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: query, value: String(value))]
        var req = URLRequest(url: comps.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148", forHTTPHeaderField: "User-Agent")
        req.setValue("https://live.bilibili.com/", forHTTPHeaderField: "Referer"); req.httpShouldHandleCookies = false
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw LiveMonitorError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw LiveMonitorError.httpStatus(http.statusCode) }
        guard let env = try? JSONDecoder().decode(Envelope<T>.self, from: data) else { throw LiveMonitorError.invalidResponse }
        guard env.code == 0 else { throw LiveMonitorError.apiCode(env.code) }
        guard let payload = env.data else { throw LiveMonitorError.invalidResponse }; return payload
    }
}

private struct FlexInt: Decodable {
    let value: Int64
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let v = try? c.decode(Int64.self) { value = v }
        else if let s = try? c.decode(String.self), let v = Int64(s) { value = v }
        else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "Expected an integer or integer string") }
    }
}
private struct Envelope<T: Decodable>: Decodable {
    let code: Int; let data: T?; enum CodingKeys: String, CodingKey { case code, data }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = Int(try c.decode(FlexInt.self, forKey: .code).value)
        data = code == 0 ? try c.decodeIfPresent(T.self, forKey: .data) : nil
    }
}
private struct MasterData: Decodable { let room_id: FlexInt }; private struct RoomData: Decodable { let live_status: FlexInt }; private struct RoomInfo: Decodable { let title: String? }
