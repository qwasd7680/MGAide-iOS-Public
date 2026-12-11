import Foundation
import Network
import OSLog

private let radarUdpLogger = Logger(subsystem: "com.Maverick-Charmer.MGAide-Next", category: "RadarUDP")

/// Bonjour supplies addresses; periodic UDP unicasts refresh Android's radar presence.
class UdpRadarChannel {
    static let port: UInt16 = 38210
    private let queue = DispatchQueue(label: "radar.udp"), peerPort: UInt16
    private var listener: NWListener?, timer: DispatchSourceTimer?, payload: Data?, myUid = "", session = UUID(), receiveReady = false, sendError: String?, receiveError: String?
    private var sends: [UUID: NWConnection] = [:], receives: [UUID: NWConnection] = [:], peers: [String: (host: String, seen: Date)] = [:]
    var onStateChanged: ((RadarChannelState) -> Void)?, onDeviceDiscovered: ((String, String, String, Bool, Int) -> Void)?

    init(peerPort: UInt16 = UdpRadarChannel.port) { self.peerPort = peerPort }
    func updatePeer(uid: String, host: String) { queue.async { [self] in rememberPeer(uid: uid, host: host) } }
    func stop() { queue.async { [self] in stopOnQueue() } }

    func start(uid: String, name: String, isAdmin: Bool, greeting: String? = nil, lat: Double? = nil, lon: Double? = nil) {
        queue.async { [self] in
            stopOnQueue(); myUid = uid
            let f = ["MGAIDE_RADAR_V1", uid, name, isAdmin ? "1" : "0", lat.map(String.init(describing:)) ?? "", lon.map(String.init(describing:)) ?? "", greeting ?? ""]
            payload = Data(f.map(RadarChatWire.field).joined(separator: "|").utf8); startListening()
            let hb = DispatchSource.makeTimerSource(queue: queue); hb.schedule(deadline: .now() + 3, repeating: 3)
            hb.setEventHandler { [weak self] in guard let self else { return }; self.peers = self.peers.filter { Date().timeIntervalSince($0.value.seen) < 15 }; self.peers.values.forEach { self.send(to: $0.host) } }
            timer = hb; hb.resume()
        }
    }
    private func stopOnQueue() {
        session = UUID(); timer?.cancel(); timer = nil; listener?.cancel(); listener = nil
        sends.values.forEach { $0.stateUpdateHandler = nil; $0.cancel() }; sends.removeAll()
        receives.values.forEach { $0.cancel() }; receives.removeAll()
        peers.removeAll(); payload = nil; receiveReady = false; sendError = nil; receiveError = nil
    }
    private func rememberPeer(uid: String, host: String) {
        guard payload != nil, !uid.isEmpty, uid != myUid, !host.isEmpty else { return }
        let changed = peers[uid]?.host != host; peers[uid] = (host, Date()); if changed { send(to: host) }
    }
    private func reportState() { onStateChanged?((receiveError ?? sendError).map(RadarChannelState.unavailable) ?? (receiveReady ? .ready : .starting)) }
    private func send(to host: String) {
        guard let payload, sends.count < 32, let port = NWEndpoint.Port(rawValue: peerPort) else { return }
        let id = UUID(), gen = session, conn = NWConnection(host: NWEndpoint.Host(host), port: port, using: .udp); sends[id] = conn
        func finish(_ err: NWError?) {
            guard self.session == gen, self.sends.removeValue(forKey: id) != nil else { return }
            conn.stateUpdateHandler = nil; conn.cancel()
            if let err { self.sendError = "局域网发送失败，请检查网络与本地网络权限"; radarUdpLogger.error("[RadarUDP] 单播失败 \(host): \(err.localizedDescription)") } else { self.sendError = nil }
            self.reportState()
        }
        conn.stateUpdateHandler = { state in
            if case .ready = state { conn.send(content: payload, completion: .contentProcessed { finish($0) }) }
            else if case .failed(let e) = state { finish(e) } else if case .waiting(let e) = state { finish(e) }
        }
        conn.start(queue: queue); queue.asyncAfter(deadline: .now() + 5) { finish(.posix(.ETIMEDOUT)) }
    }
    private func startListening() {
        let gen = session
        do { let p = NWParameters.udp; p.allowLocalEndpointReuse = true; listener = try NWListener(using: p, on: NWEndpoint.Port(rawValue: Self.port)!) }
        catch { receiveError = error.localizedDescription; reportState(); return }
        listener?.stateUpdateHandler = { [weak self] state in
            guard let self, self.session == gen else { return }
            if case .ready = state { self.receiveReady = true; self.receiveError = nil; self.reportState(); radarUdpLogger.debug("[RadarUDP] 监听端口 \(Self.port)") }
            else if case .failed(let e) = state { self.receiveReady = false; self.receiveError = e.localizedDescription; self.reportState() }
            else if case .waiting(let e) = state { self.receiveReady = false; self.receiveError = e.localizedDescription; self.reportState() }
        }
        listener?.newConnectionHandler = { [weak self] conn in
            guard let self, self.session == gen, self.receives.count < 32 else { conn.cancel(); return }
            let id = UUID(); self.receives[id] = conn; conn.start(queue: self.queue)
            conn.receiveMessage { [weak self] data, _, _, _ in
                guard let self, self.session == gen else { conn.cancel(); return }
                if let data, let text = String(data: data, encoding: .utf8), let peer = Self.parse(text),
                   case .hostPort(let host, _) = conn.currentPath?.remoteEndpoint ?? conn.endpoint, peer.uid != self.myUid {
                    self.rememberPeer(uid: peer.uid, host: "\(host)"); self.onDeviceDiscovered?(peer.uid, peer.name, "\(host)", peer.admin, 0)
                }
                self.receives.removeValue(forKey: id)?.cancel()
            }
            self.queue.asyncAfter(deadline: .now() + 5) { self.receives.removeValue(forKey: id)?.cancel() }
        }
        listener?.start(queue: queue)
    }
    static func parse(_ text: String) -> (uid: String, name: String, admin: Bool)? {
        let f = text.split(separator: "|", maxSplits: 6, omittingEmptySubsequences: false).map(String.init)
        return (f.count >= 4 && f[0] == "MGAIDE_RADAR_V1" && !f[1].isEmpty) ? (f[1], f[2], f[3] == "1") : nil
    }
}
