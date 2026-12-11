import Foundation

enum MusicWidgetRoute: String {
    case player = "music-player"
    case search = "music-search"
    case favorites = "music-favorites"
    var url: URL { URL(string: "mgaide://\(rawValue)")! }
}

enum MusicWidgetKind: String {
    case player = "MGAideMusicPlayer"
    case lyrics = "MGAideMusicLyrics"
    case shortcuts = "MGAideMusicShortcuts"
}

struct MusicWidgetSnapshot: Codable {
    struct Lyric: Codable {
        let position: TimeInterval
        let text: String
    }

    let title: String
    let artist: String
    let capturedAt: Date
    let position: TimeInterval
    let duration: TimeInterval
    let isPlaying: Bool
    let lyrics: [Lyric]

    init(title: String, artist: String, capturedAt: Date, position: TimeInterval, duration: TimeInterval, isPlaying: Bool, lyrics: [Lyric]) {
        self.title = title; self.artist = artist; self.capturedAt = capturedAt
        self.position = position.isFinite ? max(0, position) : 0
        self.duration = duration.isFinite ? max(0, duration) : 0
        self.isPlaying = isPlaying
        let clean = lyrics.filter { $0.position.isFinite }
        var isSorted = true
        if clean.count > 1 {
            for i in 1..<clean.count where clean[i].position < clean[i - 1].position { isSorted = false; break }
        }
        self.lyrics = isSorted ? clean : clean.sorted { $0.position < $1.position }
    }

    private static let storageKey = "musicWidget.snapshot"
    static let visibilityKey = "mgaide.showPlaybackOnWidgets"
    private static let sharedDefaults = UserDefaults(suiteName: LiveMonitorConstants.appGroupIdentifier)

    static func load() -> Self? {
        guard let data = sharedDefaults?.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    static func save(_ snapshot: Self?) {
        guard let snapshot else { sharedDefaults?.removeObject(forKey: storageKey); return }
        // Sanitize non-finite values so encoding never fails and wipes a saved snapshot.
        let safe = Self(title: snapshot.title, artist: snapshot.artist, capturedAt: snapshot.capturedAt,
                        position: snapshot.position, duration: snapshot.duration, isPlaying: snapshot.isPlaying, lyrics: snapshot.lyrics)
        if let data = try? JSONEncoder().encode(safe) { sharedDefaults?.set(data, forKey: storageKey) }
    }

    func lyric(at date: Date) -> String? {
        guard !lyrics.isEmpty else { return nil }
        let elapsed = isPlaying ? max(0, date.timeIntervalSince(capturedAt)) : 0
        let current = duration > 0 ? min(position + elapsed, duration) : position + elapsed
        // Upper-bound binary search: O(log L)
        var lo = 0, hi = lyrics.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if lyrics[mid].position <= current { lo = mid + 1 } else { hi = mid }
        }
        return lo > 0 ? lyrics[lo - 1].text : nil
    }

    func lyricUpdateDates(after date: Date) -> [Date] {
        guard isPlaying, duration > 0 else { return [] }
        var result: [Date] = [], lastDate = date
        for line in lyrics where line.position > position && line.position < duration {
            let next = capturedAt.addingTimeInterval(line.position - position)
            guard next.timeIntervalSince(lastDate) >= 5 else { continue }
            result.append(next); lastDate = next
            if result.count == 24 { break }
        }
        return result
    }
}
