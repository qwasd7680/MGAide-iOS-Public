import Foundation
import SwiftData

@Model
final class RadarCaptureRecordEntity {
	@Attribute(.unique) var captureKey: String
	var uid: String
	var name: String
	var capturedAt: Date
	var city: String?
	var latitude: Double?
	var longitude: Double?
	var greeting: String?

	init(uid: String, name: String, capturedAt: Date = .now, city: String? = nil,
		 latitude: Double? = nil, longitude: Double? = nil, greeting: String? = nil) {
		self.captureKey = "\(uid)_\(capturedAt.timeIntervalSince1970)"
		self.uid = uid; self.name = name; self.capturedAt = capturedAt
		self.city = city; self.latitude = latitude; self.longitude = longitude; self.greeting = greeting
	}

	var toRecord: RadarCaptureRecord {
		RadarCaptureRecord(uid: uid, name: name, capturedAt: capturedAt, city: city, latitude: latitude, longitude: longitude, greeting: greeting)
	}
}
