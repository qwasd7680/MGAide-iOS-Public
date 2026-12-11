import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
	case system
	case simplifiedChinese = "zh-Hans"
	case cantonese = "yue-Hant"
	case japanese = "ja"
	case english = "en"

	static let preferenceKey = "mgaide.language"
	var id: String { rawValue }

	private nonisolated(unsafe) static let cacheLock = NSLock()
	private nonisolated(unsafe) static var bundleCache: [AppLanguage: Bundle] = [:]
	private nonisolated(unsafe) static var templateCache: [AppLanguage: [String: String]] = [:]
	private nonisolated(unsafe) static var defaultsCache: [String: UserDefaults] = [:]

	private static func suiteDefaults(_ appGroup: String) -> UserDefaults? {
		cacheLock.lock(); defer { cacheLock.unlock() }
		if let cached = defaultsCache[appGroup] { return cached }
		guard let d = UserDefaults(suiteName: appGroup) else { return nil }
		defaultsCache[appGroup] = d
		return d
	}

	private static func template(for key: String, language: AppLanguage) -> String {
		cacheLock.lock()
		if let hit = templateCache[language]?[key] { cacheLock.unlock(); return hit }
		var b = bundleCache[language]
		cacheLock.unlock()
		if b == nil, let path = Bundle.main.path(forResource: language.rawValue, ofType: "lproj"), let loaded = Bundle(path: path) {
			b = loaded
			cacheLock.lock(); bundleCache[language] = loaded; cacheLock.unlock()
		}
		let resolved = b?.localizedString(forKey: key, value: key, table: nil) ?? key
		cacheLock.lock()
		templateCache[language, default: [:]][key] = resolved
		cacheLock.unlock()
		return resolved
	}

	static func widgetPreference(in appGroup: String) -> Self {
		suiteDefaults(appGroup)?.string(forKey: preferenceKey).flatMap(Self.init(rawValue:)) ?? .system
	}

	@discardableResult
	func shareWithWidgets(in appGroup: String) -> Bool {
		guard let defaults = Self.suiteDefaults(appGroup),
			defaults.string(forKey: Self.preferenceKey) != rawValue else { return false }
		defaults.set(rawValue, forKey: Self.preferenceKey)
		return true
	}

	func resolved(preferredLanguages: [String] = Locale.preferredLanguages) -> Self {
		guard self == .system else { return self }
		for identifier in preferredLanguages {
			let tag = identifier.replacingOccurrences(of: "_", with: "-").lowercased().split(separator: "-")
			switch tag.first {
			case "yue": return .cantonese
			case "zh":
				if tag.contains("hans") { return .simplifiedChinese }
				return tag.contains("hk") || tag.contains("mo") ? .cantonese : .simplifiedChinese
			case "ja": return .japanese
			case "en": return .english
			default: continue
			}
		}
		return .simplifiedChinese
	}

	var locale: Locale { Locale(identifier: resolved().rawValue) }

	func text(_ key: String, _ arguments: CVarArg...) -> String {
		let language = resolved()
		let tmpl = Self.template(for: key, language: language)
		return arguments.isEmpty ? tmpl : String(format: tmpl, locale: language.locale, arguments: arguments)
	}
}
