import Foundation

enum RadarTrend { case approaching, steady, receding }

enum RadarChannel: String { case ble = "BLE", udp = "UDP", nsd = "NSD" }

struct RadarUser: Identifiable {
	let deviceId: String
	var name, avatarUrl: String
	var distanceMeters: Double
	var distanceText: String
	var technologies: [RadarChannel]
	var rssi: Int
	var isAdmin: Bool
	var lastSeenAt: Date
	var trend: RadarTrend
	var greeting, hostAddress: String?
	var headingDeg, confidence: Float?
	var id: String { deviceId }
}

struct ChatMessage: Identifiable, Codable {
	let id: UUID
	let fromUid, fromName, text: String
	let at: Date
	let mine: Bool

	init(fromUid: String, fromName: String, text: String, at: Date, mine: Bool, id: UUID = UUID()) {
		self.id = id; self.fromUid = fromUid; self.fromName = fromName; self.text = text; self.at = at; self.mine = mine
	}

	private enum CodingKeys: String, CodingKey { case id, fromUid, fromName, text, at, mine }

	init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
		fromUid = try c.decode(String.self, forKey: .fromUid)
		fromName = try c.decode(String.self, forKey: .fromName)
		text = try c.decode(String.self, forKey: .text)
		at = try c.decode(Date.self, forKey: .at)
		mine = try c.decode(Bool.self, forKey: .mine)
	}
}

struct RadarCaptureRecord: Codable {
	let uid, name: String
	let capturedAt: Date
	let city: String?
	let latitude, longitude: Double?
	let greeting: String?
}

enum RadarChannelState: Equatable {
	case starting, ready, unavailable(String)

	var title: String {
		switch self {
		case .starting: return "正在启动"
		case .ready: return "正在发现"
		case .unavailable(let reason): return reason
		}
	}
}
