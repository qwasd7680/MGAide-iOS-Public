import Foundation
import Network
import OSLog

private let radarNsdLogger = Logger(subsystem: "com.Maverick-Charmer.MGAide-Next", category: "RadarNSD")

/// Resolve Bonjour services before publishing peers: a service name alone is not a chat address.
class NsdRadarChannel: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private let serviceType = "_mgaide-radar._udp."
    private var browser: NetServiceBrowser?, service: NetService?, timer: Timer?, services: [NetService] = [], resolving: Set<ObjectIdentifier> = []
    private var published = false, browsing = false, myUid = "", publishError: String?, browseError: String?
    var onStateChanged: ((RadarChannelState) -> Void)?, onDeviceDiscovered: ((String, String, String, Bool, Int) -> Void)?

    func start(uid: String, name: String, isAdmin: Bool, lat: Double? = nil, lon: Double? = nil, greeting: String? = nil) {
        guard browser == nil else { return }
        myUid = uid; published = false; browsing = false; publishError = nil; browseError = nil
        let pub = NetService(domain: "local.", type: serviceType, name: "MGAide-\(uid.suffix(5))", port: Int32(RadarChat.port))
        var txt = ["uid": uid, "name": Self.encodeTXT(name), "admin": isAdmin ? "1" : "0"]
        if let lat { txt["lat"] = String(lat) }; if let lon { txt["lon"] = String(lon) }; if let greeting { txt["greeting"] = Self.encodeTXT(greeting) }
        pub.setTXTRecord(NetService.data(fromTXTRecord: txt.mapValues { Data($0.utf8) }))
        pub.delegate = self; service = pub; pub.publish()
        let b = NetServiceBrowser(); b.delegate = self; browser = b; b.searchForServices(ofType: serviceType, inDomain: "local.")
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            self?.services.forEach { if $0.addresses?.isEmpty != false { self?.resolve($0) } else { self?.report($0) } }
        }
    }
    func stop() {
        timer?.invalidate(); timer = nil; browser?.stop(); browser = nil; service?.stop(); service = nil
        services.forEach { $0.stopMonitoring(); $0.stop() }; services.removeAll(); resolving.removeAll(); published = false; browsing = false
    }
    private func reportReadiness() { onStateChanged?((publishError ?? browseError).map(RadarChannelState.unavailable) ?? (published && browsing ? .ready : .starting)) }
    private func isTracked(_ s: NetService) -> Bool { services.contains { $0 === s } }
    private func resolve(_ s: NetService) { if resolving.insert(ObjectIdentifier(s)).inserted { s.resolve(withTimeout: 5) } }

    func netServiceDidPublish(_ sender: NetService) { guard sender === service else { return }; published = true; publishError = nil; radarNsdLogger.debug("[RadarNSD] Bonjour 服务发布成功"); reportReadiness() }
    func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
        guard sender === service else { return }; let code = errorDict[NetService.errorCode]?.intValue ?? 0
        published = false; publishError = "本地网络服务发布失败（\(code)）"; radarNsdLogger.error("[RadarNSD] 发布失败：\(code)"); reportReadiness()
    }
    func netServiceBrowserWillSearch(_ browser: NetServiceBrowser) { guard browser === self.browser else { return }; browsing = true; browseError = nil; radarNsdLogger.debug("[RadarNSD] Bonjour 浏览已启动"); reportReadiness() }
    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        guard browser === self.browser else { return }; let code = errorDict[NetService.errorCode]?.intValue ?? 0
        browsing = false; browseError = "本地网络发现失败，请在系统设置中检查权限"; radarNsdLogger.error("[RadarNSD] 浏览失败：\(code)"); reportReadiness()
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) { guard browser === self.browser, !services.contains(service) else { return }; services.append(service); service.delegate = self; resolve(service) }
    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        guard browser === self.browser else { return }
        services.filter { $0 == service }.forEach { resolving.remove(ObjectIdentifier($0)); $0.stopMonitoring(); $0.stop() }
        services.removeAll { $0 == service }
    }
    func netServiceDidResolveAddress(_ sender: NetService) { guard isTracked(sender) else { return }; resolving.remove(ObjectIdentifier(sender)); sender.startMonitoring(); report(sender) }
    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) { guard isTracked(sender) else { return }; resolving.remove(ObjectIdentifier(sender)); radarNsdLogger.debug("[RadarNSD] 地址解析失败，将重试") }
    func netService(_ sender: NetService, didUpdateTXTRecord data: Data) { if isTracked(sender) { report(sender) } }

    // Android uses URLEncoder for TXT fields; encode literal + and % as well as Unicode.
    static func encodeTXT(_ text: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"); var result = ""
        for ch in text {
            let enc = String(ch).addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            guard result.utf8.count + enc.utf8.count <= 240 else { break }; result += enc
        }
        return result
    }
    static func decodeTXT(_ text: String) -> String { text.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? text }

    private func report(_ sender: NetService) {
        guard let data = sender.txtRecordData() else { return }
        let txt = NetService.dictionary(fromTXTRecord: data)
        let value: (String) -> String = { txt[$0].flatMap { String(data: $0, encoding: .utf8) } ?? "" }
        let uid = value("uid"); guard !uid.isEmpty, uid != myUid else { return }
        for address in (sender.addresses ?? []).sorted(by: { $0.count < $1.count }) {
            let host: String? = address.withUnsafeBytes { raw in
                guard let ptr = raw.baseAddress?.assumingMemoryBound(to: sockaddr.self) else { return nil }
                var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                return getnameinfo(ptr, socklen_t(address.count), &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0 ? String(cString: name) : nil
            }
            if let host { onDeviceDiscovered?(uid, Self.decodeTXT(value("name")), host, value("admin") == "1", 0); return }
        }
    }
}
