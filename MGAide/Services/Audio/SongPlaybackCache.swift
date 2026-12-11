import CryptoKit
import Foundation
import UniformTypeIdentifiers

private extension URL { var canonicalPath: String { resolvingSymlinksInPath().standardizedFileURL.path } }

actor SongPlaybackCache {
    struct Entry: Identifiable { let item: MusicItem, file: URL, bytes: Int64, date: Date; var id: URL { file } }
    private struct DownloadMetadata: Codable { let item: MusicItem; let bytes: Int; let modified: Date }
    static let shared = SongPlaybackCache(), automaticCachingKey = "mgaide.audio.cacheOnWiFi", didChange = Notification.Name("MGAide.songStorageChanged")
    static let root = URL.cachesDirectory.appendingPathComponent("PlayedSongs", isDirectory: true), downloads = URL.documentsDirectory.appendingPathComponent("MGAide Downloads", isDirectory: true)
    private let cacheDirectory: URL, downloadDirectory: URL, files = FileManager.default, decoder = JSONDecoder(), encoder = JSONEncoder()
    init(cacheDirectory: URL = SongPlaybackCache.root, downloadDirectory: URL = SongPlaybackCache.downloads) { self.cacheDirectory = cacheDirectory; self.downloadDirectory = downloadDirectory }

    private func notifyChange() { NotificationCenter.default.post(name: Self.didChange, object: nil) }
    private nonisolated static func sha256Hex(_ string: String) -> String {
        let digest = SHA256.hash(data: Data(string.utf8)), hex = Array("0123456789abcdef".utf8)
        return String(unsafeUninitializedCapacity: 64) { buf in var i = 0; for b in digest { buf[i] = hex[Int(b >> 4)]; buf[i + 1] = hex[Int(b & 0xF)]; i += 2 }; return 64 }
    }
    private nonisolated static func audioFilename(for source: URL) -> String {
        let ext = source.pathExtension.lowercased(); return "audio." + (UTType(filenameExtension: ext)?.conforms(to: .audio) == true ? ext : "mp3")
    }
    nonisolated static func directory(for source: URL, in root: URL = root) -> URL { root.appendingPathComponent(sha256Hex(source.absoluteString), isDirectory: true) }
    nonisolated static func audioFile(for source: URL, in root: URL = root) -> URL { directory(for: source, in: root).appendingPathComponent(audioFilename(for: source)) }
    nonisolated static func localAudio(for source: URL) -> URL? { let f = audioFile(for: source); return FileManager.default.isReadableFile(atPath: f.path) ? f : nil }

    func cacheWhilePlaying(_ item: MusicItem, source: URL) async throws {
        guard ["https", "http"].contains(source.scheme?.lowercased() ?? ""), source.pathExtension.lowercased() != "m3u8", !files.fileExists(atPath: Self.audioFile(for: source, in: cacheDirectory).path) else { return }
        try await Task.sleep(for: .seconds(6)); try Task.checkCancellation()
        var req = URLRequest(url: source); req.allowsCellularAccess = false; req.allowsExpensiveNetworkAccess = false; req.allowsConstrainedNetworkAccess = false
        let (file, response) = try await URLSession.shared.download(for: req); defer { try? files.removeItem(at: file) }
        try Task.checkCancellation(); guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return }
        let mime = http.mimeType?.lowercased() ?? ""
        guard mime.hasPrefix("audio/") || mime == "application/octet-stream" || mime.isEmpty, UserDefaults.standard.object(forKey: Self.automaticCachingKey) as? Bool ?? true else { return }
        try commit(item, audio: file, source: source)
    }

    func commit(_ item: MusicItem, audio: URL, source: URL) throws {
        let target = Self.audioFile(for: source, in: cacheDirectory); guard !files.fileExists(atPath: target.path) else { return }
        guard (try audio.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) > 0 else { throw URLError(.zeroByteResource) }
        try files.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        let staging = cacheDirectory.appendingPathComponent("." + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false); defer { try? files.removeItem(at: staging) }
        try encoder.encode(item).write(to: staging.appendingPathComponent("item.json"))
        try files.moveItem(at: audio, to: staging.appendingPathComponent(target.lastPathComponent))
        let targetDir = target.deletingLastPathComponent(); if files.fileExists(atPath: targetDir.path) { try? files.removeItem(at: targetDir) }
        try files.moveItem(at: staging, to: targetDir); notifyChange()
    }

    func entries(downloaded: Bool) throws -> [Entry] {
        let dir = downloaded ? downloadDirectory : cacheDirectory; guard files.fileExists(atPath: dir.path) else { return [] }
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey], keySet = Set(keys)
        let children = try files.contentsOfDirectory(at: dir, includingPropertiesForKeys: downloaded ? keys : nil, options: [.skipsHiddenFiles])
        return children.compactMap { child in
            if downloaded {
                guard UTType(filenameExtension: child.pathExtension)?.conforms(to: .audiovisualContent) == true,
                      let vals = try? child.resourceValues(forKeys: keySet), vals.isRegularFile == true, let bytes = vals.fileSize, bytes > 0 else { return nil }
                let item = downloadedItem(for: child, size: bytes, modified: vals.contentModificationDate)
                    ?? MusicItem(index: 0, title: child.deletingPathExtension().lastPathComponent, cover: "", down: child.absoluteString, url: child.absoluteString, lyrics: "", date: "", year: "", bvId: "", bvLink: "", artist: "", tag: nil)
                return Entry(item: item, file: child, bytes: Int64(bytes), date: vals.contentModificationDate ?? .distantPast)
            }
            guard let data = try? Data(contentsOf: child.appendingPathComponent("item.json")), let cached = try? decoder.decode(MusicItem.self, from: data),
                  let source = cached.playbackURL, Self.sha256Hex(source.absoluteString) == child.lastPathComponent else { return nil }
            let audio = child.appendingPathComponent(Self.audioFilename(for: source))
            guard let vals = try? audio.resourceValues(forKeys: keySet), vals.isRegularFile == true, let bytes = vals.fileSize, bytes > 0 else { return nil }
            return Entry(item: cached, file: audio, bytes: Int64(bytes), date: vals.contentModificationDate ?? .distantPast)
        }.sorted { $0.date > $1.date }
    }

    func remove(_ entries: [Entry], downloaded: Bool) throws {
        guard !entries.isEmpty else { return }
        let rootPath = (downloaded ? downloadDirectory : cacheDirectory).canonicalPath; var deletedAny = false
        defer { if deletedAny { notifyChange() } }
        for entry in entries {
            let target = downloaded ? entry.file : entry.file.deletingLastPathComponent()
            guard target.deletingLastPathComponent().canonicalPath == rootPath else { throw CocoaError(.fileWriteNoPermission) }
            if files.fileExists(atPath: target.path) { try files.removeItem(at: target); deletedAny = true }
            if downloaded { try? files.removeItem(at: metadataURL(for: target)) }
        }
    }

    func keepDownload(_ entry: Entry) throws { _ = try keepDownload(file: entry.file, item: entry.item) }
    func keepDownloads(_ entries: [Entry]) -> (saved: Int, failed: Int) {
        var saved = 0, failed = 0
        for e in entries { do { _ = try keepDownload(file: e.file, item: e.item, notify: false); saved += 1 } catch { failed += 1 } }
        if saved > 0 { notifyChange() }; return (saved, failed)
    }

    func keepDownload(file: URL, item: MusicItem, notify: Bool = true) throws -> URL {
        let name = MusicDownloadService.fileName(title: item.title, artist: item.artist, extension: file.pathExtension.isEmpty ? "mp3" : file.pathExtension, mode: AppSettings.downloadNamingMode)
        let target = downloadDirectory.appendingPathComponent(name); try files.createDirectory(at: downloadDirectory, withIntermediateDirectories: true)
        if files.fileExists(atPath: target.path) {
            guard downloadedItem(for: target)?.playbackKey == item.playbackKey || files.contentsEqual(atPath: file.path, andPath: target.path) else { throw CocoaError(.fileWriteFileExists) }
        } else {
            let staging = downloadDirectory.appendingPathComponent("." + UUID().uuidString); defer { try? files.removeItem(at: staging) }
            try files.copyItem(at: file, to: staging); try files.moveItem(at: staging, to: target)
        }
        recordDownload(file: target, item: item, notify: notify); return target
    }

    private func metadataURL(for file: URL) -> URL { downloadDirectory.appendingPathComponent(".catalog", isDirectory: true).appendingPathComponent(Self.sha256Hex(file.lastPathComponent) + ".json") }

    private func downloadedItem(for file: URL, size: Int? = nil, modified: Date? = nil) -> MusicItem? {
        guard let data = try? Data(contentsOf: metadataURL(for: file)), let meta = try? decoder.decode(DownloadMetadata.self, from: data) else { return nil }
        let (fileSize, fileMod): (Int?, Date?) = (size != nil && modified != nil) ? (size, modified) : { () -> (Int?, Date?) in let v = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]); return (v?.fileSize, v?.contentModificationDate) }()
        return (meta.bytes == fileSize && meta.modified == fileMod) ? meta.item : nil
    }

    func recordDownload(file: URL, item: MusicItem, notify: Bool = true) {
        guard file.deletingLastPathComponent().canonicalPath == downloadDirectory.canonicalPath, let source = item.playbackURL, !source.isFileURL,
              let vals = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]), let size = vals.fileSize, let modified = vals.contentModificationDate else { return }
        let url = metadataURL(for: file); try? files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(DownloadMetadata(item: item, bytes: size, modified: modified)).write(to: url, options: .atomic)
        if notify { notifyChange() }
    }
}
