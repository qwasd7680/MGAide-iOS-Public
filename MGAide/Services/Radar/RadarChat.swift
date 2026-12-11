import Foundation
import Network

/// Android-compatible newline framing. TCP callbacks are arbitrary byte fragments.
enum RadarChatWire {
    static let maxLine = 1_504_096, maxFile = 64 * 1024 * 1024, maxHeader = 16_384
    static func field(_ v: String) -> String { body(v).replacingOccurrences(of: "|", with: " ") }
    static func body(_ v: String) -> String { v.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ") }
    static func isDigits(_ s: String) -> Bool { !s.isEmpty && s.utf8.allSatisfy { (48...57).contains($0) } }
    static func decodeB64(_ s: String) -> String? { Data(base64Encoded: s).flatMap { String(data: $0, encoding: .utf8) } }
    static func line(uid: String, name: String, body: String) -> String { "MGAIDE_CHAT|\(field(uid))|\(field(name))|\(body)\n" }
    static func parse(_ data: Data) -> (String, String, String)? {
        guard data.count <= maxLine, let raw = String(data: data, encoding: .utf8) else { return nil }
        let body = raw.trimmingCharacters(in: .newlines); guard !body.contains("\n"), !body.contains("\r") else { return nil }
        let p = body.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
        guard p.count == 4, p[0] == "MGAIDE_CHAT", !p[1].isEmpty, !p[3].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              RadarMedia.parts(p[3]) != nil || p[3].utf16.count <= 200 else { return nil }
        return (p[1], p[2], p[3])
    }
}

/// Parsed only once per upload, before buffering its file bytes.
struct RadarChatUploadHeader {
    let uid, name, filename, name64: String; let size: Int
    static func parse(_ data: Data) -> RadarChatUploadHeader? {
        guard data.count <= RadarChatWire.maxHeader, let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\r\n"); guard lines.first == "POST /file HTTP/1.1" else { return nil }
        var h: [String: String] = [:]
        for line in lines.dropFirst() {
            let pair = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false); guard pair.count == 2 else { return nil }
            let key = pair[0].lowercased(); guard h[key] == nil else { return nil }; h[key] = pair[1].trimmingCharacters(in: .whitespaces)
        }
        guard let len = h["content-length"], RadarChatWire.isDigits(len), let size = Int(len), size <= RadarChatWire.maxFile,
              let uid = h["x-mgaide-uid"], !uid.isEmpty, let name64 = h["x-mgaide-file-name"],
              let filename = RadarChatWire.decodeB64(name64), !filename.isEmpty else { return nil }
        return RadarChatUploadHeader(uid: uid, name: h["x-mgaide-name"].flatMap(RadarChatWire.decodeB64) ?? "", filename: filename, name64: name64, size: size)
    }
}

/// Public methods, history, and callbacks are main-thread owned; Network state belongs to `queue`.
final class RadarChat {
    static let port: UInt16 = 38212
    private static let postPrefix = Data("POST ".utf8), headerBoundary = Data("\r\n\r\n".utf8)
    private let queue = DispatchQueue(label: "radar.chat.transport"), historyURL: URL
    private var messages: [String: [ChatMessage]] = [:], historyLoadError: String?, myUid = "", myName = "", session: UUID?, pendingSends: [UUID: (Bool) -> Void] = [:]
    private var transportSession: UUID?, listener: NWListener?, connections: [UUID: Connection] = [:] // queue-only
    var onMessageReceived: ((String, ChatMessage) -> Void)?, onError: ((String) -> Void)?, onStateChanged: ((RadarChannelState) -> Void)?

    private final class Connection {
        let network: NWConnection; var buffer = Data(), upload: RadarChatUploadHeader?, timeout: DispatchWorkItem?, onTimeout: (() -> Void)?, onCancel: (() -> Void)?
        init(_ network: NWConnection) { self.network = network }
    }

    init(historyURL: URL? = nil) {
        self.historyURL = historyURL ?? RadarMedia.appSupport.appendingPathComponent("radar-chat.json")
        do { messages = try JSONDecoder().decode([String: [ChatMessage]].self, from: Data(contentsOf: self.historyURL)); persistHistory() }
        catch let e as CocoaError where e.code == .fileReadNoSuchFile {} catch { historyLoadError = "聊天记录读取失败，原文件已保留：\(error.localizedDescription)" }
    }

    func start(uid: String, name: String) {
        dispatchPrecondition(condition: .onQueue(.main))
        myUid = uid; myName = name; if let err = historyLoadError { onError?(err) }; guard session == nil else { return }
        guard !uid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { onStateChanged?(.unavailable("请先设置雷达身份")); return }
        let token = UUID(); session = token; onStateChanged?(.starting)
        queue.async { [weak self] in
            guard let self else { return }; self.transportSession = token
            do {
                let p = NWParameters.tcp; p.allowLocalEndpointReuse = true
                let server = try NWListener(using: p, on: NWEndpoint.Port(rawValue: Self.port)!); self.listener = server
                server.stateUpdateHandler = { [weak self, weak server] state in
                    guard let self, let server, self.transportSession == token, self.listener === server else { return }
                    if case .ready = state { self.onMain(session: token) { self.onStateChanged?(.ready) } }
                    else if case .waiting(let e) = state { self.onMain(session: token) { self.onStateChanged?(.unavailable("聊天连接等待网络：\(e.localizedDescription)")) } }
                    else if case .failed(let e) = state { self.listener = nil; server.cancel(); self.onMain(session: token) { self.onStateChanged?(.unavailable("聊天监听失败：\(e.localizedDescription)")) } }
                }
                server.newConnectionHandler = { [weak self, weak server] net in
                    guard let self, let server, self.transportSession == token, self.listener === server, self.connections.count < 8 else { net.cancel(); return }
                    let id = UUID(), c = Connection(net); self.connections[id] = c; net.start(queue: self.queue)
                    self.receive(c, id: id, session: token); self.scheduleTimeout(c, id: id) { [weak self] in self?.close(id) }
                }
                server.start(queue: self.queue)
            } catch { self.onMain(session: token) { self.onStateChanged?(.unavailable("聊天监听失败：\(error.localizedDescription)")) } }
        }
    }
    func stop() {
        dispatchPrecondition(condition: .onQueue(.main)); session = nil
        queue.async { [weak self] in guard let self else { return }; self.transportSession = nil; self.listener?.cancel(); self.listener = nil; Array(self.connections.keys).forEach { self.close($0) } }
        let completions = Array(pendingSends.values); pendingSends.removeAll()
        onStateChanged?(.unavailable("雷达未开启")); completions.forEach { $0(false) }
    }
    func getMessages(for peerUid: String) -> [ChatMessage] { dispatchPrecondition(condition: .onQueue(.main)); return messages[peerUid] ?? [] }
    func getAllMessages() -> [String: [ChatMessage]] { dispatchPrecondition(condition: .onQueue(.main)); return messages }

    func send(peerHost: String, text: String, peerUid: String, completion: @escaping (Bool) -> Void = { _ in }) {
        dispatchPrecondition(condition: .onQueue(.main)); let body = RadarChatWire.body(text)
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { completion(false); return }
        guard RadarMedia.parts(body) != nil || body.utf16.count <= 200 else { onError?("文字消息最多 200 字"); completion(false); return }
        let line = RadarChatWire.line(uid: myUid, name: myName, body: body)
        guard line.utf8.count <= RadarChatWire.maxLine else { onError?("附件过大，请通过文件发送"); completion(false); return }
        enqueueSend(host: peerHost, peerUid: peerUid, errorPrefix: "无法发送附件", completion: completion) { _, _ in
            let stored = try RadarMedia.materialize(body, allowLocalReference: false)
            return ([Data(line.utf8)], false, stored, RadarMedia.attachmentURL(in: stored))
        }
    }
    func sendFile(_ url: URL, peerHost: String, peerUid: String, completion: @escaping (Bool) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        enqueueSend(host: peerHost, peerUid: peerUid, errorPrefix: "无法发送文件（最大 64 MB）", completion: completion) { uid, name in
            let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
            let data = try RadarMedia.readFile(url), name64 = Data(url.lastPathComponent.utf8).base64EncodedString(), useHTTP = data.count > 1_000_000 || name64.count > 256
            let payload: [Data]
            if useHTTP {
                let h = "POST /file HTTP/1.1\r\nHost: \(RadarChatWire.field(peerHost))\r\nX-Mgaide-Uid: \(RadarChatWire.field(uid))\r\nX-Mgaide-Name: \(Data(name.utf8).base64EncodedString())\r\nX-Mgaide-File-Name: \(name64)\r\nContent-Length: \(data.count)\r\nConnection: close\r\n\r\n"
                guard h.utf8.count <= RadarChatWire.maxHeader else { throw CocoaError(.fileReadTooLarge) }; payload = [Data(h.utf8), data]
            } else {
                let l = RadarChatWire.line(uid: uid, name: name, body: "[file:\(data.base64EncodedString()):\(name64)]")
                guard l.utf8.count <= RadarChatWire.maxLine else { throw CocoaError(.fileReadTooLarge) }; payload = [Data(l.utf8)]
            }
            let local = try RadarMedia.store(data, name: url.lastPathComponent); return (payload, useHTTP, "[file:\(local.lastPathComponent):\(name64)]", local)
        }
    }
    private func enqueueSend(host: String, peerUid: String, errorPrefix: String, completion: @escaping (Bool) -> Void,
                             prepare: @escaping (String, String) throws -> (chunks: [Data], http: Bool, body: String, attachment: URL?)) {
        guard let session else { onError?("请先开启雷达再发送消息"); completion(false); return }
        guard !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !peerUid.isEmpty else { onError?("尚未获取对方局域网地址"); completion(false); return }
        let id = UUID(), uid = myUid, name = myName; pendingSends[id] = completion
        queue.async { [weak self] in
            guard let self else { return }
            guard self.transportSession == session else { self.complete(id, error: "聊天已关闭", body: nil, peerUid: peerUid, uid: uid, name: name); return }
            do {
                let req = try prepare(uid, name)
                self.transmit(req.chunks, host: host, http: req.http, id: id, session: session) { [weak self] err in self?.complete(id, error: err, body: req.body, peerUid: peerUid, uid: uid, name: name, attachment: req.attachment) }
            } catch { self.complete(id, error: "\(errorPrefix)：\(error.localizedDescription)", body: nil, peerUid: peerUid, uid: uid, name: name) }
        }
    }
    private func complete(_ id: UUID, error: String?, body: String?, peerUid: String, uid: String, name: String, attachment: URL? = nil) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }; guard let done = self.pendingSends.removeValue(forKey: id) else { self.removeAttachment(attachment); return }
            if let error { self.removeAttachment(attachment); self.onError?(error); done(false) }
            else if let body { self.append(ChatMessage(fromUid: uid, fromName: name, text: body, at: Date(), mine: true), for: peerUid); done(true) } else { done(false) }
        }
    }
    private func transmit(_ chunks: [Data], host: String, http: Bool, id: UUID, session: UUID, completion: @escaping (String?) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }; guard self.transportSession == session else { completion("聊天已关闭"); return }
            let net = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: Self.port)!, using: .tcp)
            let conn = Connection(net); self.connections[id] = conn; var finished = false
            func finish(_ err: String?) { guard !finished else { return }; finished = true; self.close(id); completion(err) }
            conn.onCancel = { finish("聊天已关闭") }
            func write(_ i: Int) {
                guard self.connections[id] === conn else { finish("聊天已关闭"); return }
                net.send(content: chunks[i], completion: .contentProcessed { err in
                    guard self.connections[id] === conn else { finish("聊天已关闭"); return }
                    if let err { finish("发送失败：\(err.localizedDescription)"); return }
                    if i + 1 < chunks.count { write(i + 1) } else if http { self.receiveReply(conn, id: id, finish: finish) } else { finish(nil) }
                })
            }
            net.stateUpdateHandler = { state in
                guard self.connections[id] === conn else { return }
                if case .ready = state { write(0) } else if case .failed(let e) = state { finish("发送失败：\(e.localizedDescription)") } else if case .cancelled = state { finish("聊天已关闭") }
            }
            net.start(queue: self.queue); self.scheduleTimeout(conn, id: id) { finish("发送超时，请确认双方雷达已开启且处于同一网络") }
        }
    }
    private func receiveReply(_ conn: Connection, id: UUID, finish: @escaping (String?) -> Void) {
        conn.network.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, done, err in
            guard let self, self.connections[id] === conn else { return }; if let data { conn.buffer.append(data) }
            if let end = conn.buffer.firstIndex(of: 10) {
                let f = String(decoding: conn.buffer[..<end], as: UTF8.self).split(separator: " ", maxSplits: 2)
                finish(f.count >= 2 && f[0] == "HTTP/1.1" && f[1] == "200" ? nil : "对方未接收文件")
            } else if done || err != nil || conn.buffer.count > 8192 { finish("对方未确认接收文件") } else { self.receiveReply(conn, id: id, finish: finish) }
        }
    }
    private func scheduleTimeout(_ conn: Connection, id: UUID, action: @escaping () -> Void) {
        conn.onTimeout = action; let work = DispatchWorkItem { [weak self, weak conn] in if let self, let conn, self.connections[id] === conn { conn.onTimeout?() } }
        conn.timeout = work; queue.asyncAfter(deadline: .now() + 60, execute: work)
    }
    private func close(_ id: UUID) {
        guard let c = connections.removeValue(forKey: id) else { return }
        c.timeout?.cancel(); c.timeout = nil; c.onTimeout = nil; c.network.stateUpdateHandler = nil; c.network.cancel()
        let cancelled = c.onCancel; c.onCancel = nil; cancelled?()
    }
    private func receive(_ conn: Connection, id: UUID, session: UUID) {
        conn.network.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, err in
            guard let self, self.connections[id] === conn, self.transportSession == session else { return }
            let previousCount = conn.buffer.count
            if let data { guard self.connections.values.reduce(0, { $0 + $1.buffer.count }) + data.count <= RadarChatWire.maxFile + RadarChatWire.maxHeader else { self.close(id); return }; conn.buffer.append(data) }
            if conn.upload != nil || conn.buffer.starts(with: Self.postPrefix) { if self.receiveFile(conn, id: id, session: session, previousCount: previousCount) { return } }
            else if let end = conn.buffer[previousCount...].firstIndex(of: 10) {
                do { if let (u, n, b) = RadarChatWire.parse(Data(conn.buffer[..<end])) { self.deliver(uid: u, name: n, body: try RadarMedia.materialize(b, allowLocalReference: false), session: session) } }
                catch { self.onMain(session: session) { self.onError?("接收的附件无效或无法保存") } }; self.close(id); return
            } else if conn.buffer.count > RadarChatWire.maxLine { self.close(id); return }
            if done || err != nil || conn.buffer.count > RadarChatWire.maxFile + RadarChatWire.maxHeader { self.close(id) } else { self.receive(conn, id: id, session: session) }
        }
    }
    private func receiveFile(_ conn: Connection, id: UUID, session: UUID, previousCount: Int) -> Bool {
        if conn.upload == nil {
            guard let boundary = conn.buffer.range(of: Self.headerBoundary, in: max(0, previousCount - 3)..<conn.buffer.count) else { if conn.buffer.count > RadarChatWire.maxHeader { close(id); return true }; return false }
            guard let header = RadarChatUploadHeader.parse(Data(conn.buffer[..<boundary.lowerBound])) else { close(id); return true }
            conn.upload = header; conn.buffer.removeSubrange(..<boundary.upperBound)
        }
        guard let upload = conn.upload else { return false }; guard conn.buffer.count <= upload.size else { close(id); return true }; guard conn.buffer.count == upload.size else { return false }
        var status = "200 OK"
        do { let f = try RadarMedia.store(conn.buffer, name: upload.filename); deliver(uid: upload.uid, name: upload.name, body: "[file:\(f.lastPathComponent):\(upload.name64)]", session: session) }
        catch { status = "500 Storage Error"; onMain(session: session) { self.onError?("附件保存失败：\(error.localizedDescription)") } }
        conn.buffer = Data()
        conn.network.send(content: Data("HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8), completion: .contentProcessed { [weak self] _ in self?.close(id) })
        return true
    }
    private func onMain(session: UUID, _ action: @escaping () -> Void) { DispatchQueue.main.async { [weak self] in if let self, self.session == session { action() } } }
    private func deliver(uid: String, name: String, body: String, session: UUID) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }; if self.session == session { self.append(ChatMessage(fromUid: uid, fromName: name, text: body, at: Date(), mine: false), for: uid) } else { self.removeAttachment(RadarMedia.attachmentURL(in: body)) }
        }
    }
    private func append(_ message: ChatMessage, for peerUid: String) { messages[peerUid, default: []].append(message); onMessageReceived?(peerUid, message); persistHistory() }
    private func persistHistory() {
        guard historyLoadError == nil else { return }; let snapshot = messages, dest = historyURL
        queue.async { [weak self] in
            do { try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true); try JSONEncoder().encode(snapshot).write(to: dest, options: .atomic) }
            catch { DispatchQueue.main.async { self?.onError?("聊天记录保存失败：\(error.localizedDescription)") } }
        }
    }
    private func removeAttachment(_ url: URL?) { if let url { queue.async { try? FileManager.default.removeItem(at: url) } } }
}

/// Media references contain only locally generated filenames; wire payloads are decoded once.
enum RadarMedia {
    static var appSupport: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    static var directory: URL { appSupport.appendingPathComponent("radar-media") }
    static func local(_ name: String) -> URL? {
        guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), name != ".", name != ".." else { return nil }
        let url = directory.appendingPathComponent(name); var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && !isDir.boolValue ? url : nil
    }
    static func readFile(_ url: URL) throws -> Data {
        let v = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard v.isRegularFile == true else { throw CocoaError(.fileReadUnsupportedScheme) }; guard let size = v.fileSize, size <= RadarChatWire.maxFile else { throw CocoaError(.fileReadTooLarge) }
        let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }; var data = Data()
        while let c = try file.read(upToCount: min(1_048_576, RadarChatWire.maxFile + 1 - data.count)), !c.isEmpty { data.append(c); guard data.count <= RadarChatWire.maxFile else { throw CocoaError(.fileReadTooLarge) } }
        return data
    }
    static func store(_ data: Data, name: String) throws -> URL {
        guard data.count <= RadarChatWire.maxFile else { throw CocoaError(.fileReadTooLarge) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let ext = (name as NSString).pathExtension.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(8)
        let url = directory.appendingPathComponent(UUID().uuidString + "." + (ext.isEmpty ? "bin" : String(ext))); try data.write(to: url, options: .atomic); return url
    }
    static func parts(_ text: String) -> [String]? {
        guard text.hasPrefix("["), text.hasSuffix("]") else { return nil }
        let p = text.dropFirst().dropLast().split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        switch p.first {
        case "emo" where p.count == 2 && !p[1].isEmpty && p[1].count <= 64 && !p[1].contains(where: { $0.isWhitespace || $0 == "[" || $0 == "]" }): return p
        case "img" where p.count == 2: return p
        case "voice" where p.count == 3 && p[2].count <= 4 && RadarChatWire.isDigits(p[2]): return p
        case "file" where p.count == 3 && !(RadarChatWire.decodeB64(p[2]) ?? "").isEmpty: return p
        default: return nil
        }
    }
    static func attachmentURL(in text: String) -> URL? { guard let p = parts(text), p[0] != "emo" else { return nil }; return local(p[1]) }
    static func materialize(_ text: String, allowLocalReference: Bool = true) throws -> String {
        guard var p = parts(text), p[0] != "emo" else { return text }
        if allowLocalReference, local(p[1]) != nil { return text }
        guard p[1].utf8.count <= ((RadarChatWire.maxFile + 2) / 3) * 4, let data = Data(base64Encoded: p[1]),
              data.count <= RadarChatWire.maxFile, p[0] == "file" || !data.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        let name = p[0] == "img" ? "image.jpg" : p[0] == "voice" ? "voice.m4a" : (RadarChatWire.decodeB64(p[2]) ?? "file.bin")
        p[1] = try store(data, name: name).lastPathComponent; return "[" + p.joined(separator: ":") + "]"
    }
}
