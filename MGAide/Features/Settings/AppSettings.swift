import Foundation

/// 应用设置数据层，统一封装 UserDefaults 持久化。
enum AppSettings {
	private static let defaults = UserDefaults.standard
	@MainActor static let audioBlocking = AudioBlockSettings()

	private enum Key {
		static let themeMode = "mgaide.themeMode"
		static let listeningStatsEnabled = "mgaide.listeningStatsEnabled"
		static let flowingBackgroundEnabled = "mgaide.flowingBackgroundEnabled"
		static let downloadNamingMode = "mgaide.downloadNamingMode"
	}

	enum ThemeMode: String, CaseIterable, Identifiable {
		case followSystem = "follow_system", light = "light", dark = "dark"
		var id: String { rawValue }
		var title: String {
			switch self {
			case .followSystem: return "跟随系统"
			case .light: return "浅色"
			case .dark: return "深色"
			}
		}
	}

	static var themeMode: ThemeMode {
		get { defaults.string(forKey: Key.themeMode).flatMap(ThemeMode.init) ?? .followSystem }
		set { defaults.set(newValue.rawValue, forKey: Key.themeMode) }
	}

	static var listeningStatsEnabled: Bool {
		get { defaults.object(forKey: Key.listeningStatsEnabled) as? Bool ?? true }
		set { defaults.set(newValue, forKey: Key.listeningStatsEnabled) }
	}

	static var flowingBackgroundEnabled: Bool {
		get { defaults.object(forKey: Key.flowingBackgroundEnabled) as? Bool ?? false }
		set { defaults.set(newValue, forKey: Key.flowingBackgroundEnabled) }
	}

	enum DownloadNamingMode: String, CaseIterable, Identifiable {
		case songArtist = "SongArtist", artistSong = "ArtistSong", songOnly = "SongOnly"
		var id: String { rawValue }
		var title: String {
			switch self {
			case .songArtist: return "歌名 - 歌手"
			case .artistSong: return "歌手 - 歌名"
			case .songOnly: return "歌名"
			}
		}
	}

	static var downloadNamingMode: DownloadNamingMode {
		get { defaults.string(forKey: Key.downloadNamingMode).flatMap(DownloadNamingMode.init) ?? .songArtist }
		set { defaults.set(newValue.rawValue, forKey: Key.downloadNamingMode) }
	}
}
