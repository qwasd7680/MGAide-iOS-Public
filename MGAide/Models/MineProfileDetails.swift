import Foundation
import SwiftData

@Model
final class BusinessCardProfileEntity {
	@Attribute(.unique) var key: String
	var residence: String
	var contact: String
	var message: String
	var contactType: String
	var updatedAt: Date

	init(key: String = "default", residence: String = "", contact: String = "", message: String = "", contactType: String = "未定义", updatedAt: Date = .now) {
		self.key = key; self.residence = residence; self.contact = contact
		self.message = message; self.contactType = contactType; self.updatedAt = updatedAt
	}
}

struct BusinessCardPayload: Codable {
	var card: BusinessCardPayloadCard, ts: Int64

	static func make(userInfo: UserInfo, cardStyle: CardStyle, profile: Profile,
					 exchangeDate: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
					 ts: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> BusinessCardPayload {
		BusinessCardPayload(card: .make(userInfo: userInfo, cardStyle: cardStyle, profile: profile, exchangeDate: exchangeDate), ts: ts)
	}
}

struct BusinessCardPayloadCard: Codable {
	var avatar: String, backgroundGradient: [String], cardStyle: Int
	var contact, contactType: String
	var exchangeDate: Int64
	var id, message, name, signature, residence: String

	static func make(userInfo: UserInfo, cardStyle: CardStyle, profile: Profile,
					 exchangeDate: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> BusinessCardPayloadCard {
		BusinessCardPayloadCard(
			avatar: userInfo.avatar, backgroundGradient: cardStyle.backgroundGradient, cardStyle: cardStyle.cardStyle,
			contact: profile.contact, contactType: profile.contactType, exchangeDate: exchangeDate,
			id: String(userInfo.uid), message: profile.message, name: userInfo.nickname,
			signature: userInfo.sign, residence: profile.residence
		)
	}
}

struct CardStyle: Codable, Hashable { var backgroundGradient: [String], cardStyle: Int }
struct Profile: Codable, Hashable { var contact, message, residence, contactType: String }
