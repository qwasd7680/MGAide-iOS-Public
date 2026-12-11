import Foundation
import SwiftData

@Model
final class ExchangedCardEntity {
	@Attribute(.unique) var exchangeKey: String
	var cardId: String
	var name: String
	var avatar: String
	var signature: String
	var exchangeDate: Date
	var cardStyle: Int
	var backgroundGradient: String
	var message: String
	var contact: String
	var contactType: String
	var residence: String
	var exchangeCity: String
	var createdAt: Date
	init(from card: IdentityCard) {
		exchangeKey = "\(card.id)_\(card.exchangeDate)"; cardId = card.id; name = card.name; avatar = card.avatar; signature = card.signature
		exchangeDate = Date(timeIntervalSince1970: Double(card.exchangeDate) / 1000); cardStyle = card.cardStyle ?? 0
		backgroundGradient = (card.backgroundGradient ?? []).joined(separator: ","); message = card.message ?? ""
		contact = card.contact ?? ""; contactType = card.contactType ?? ""; residence = card.residence ?? ""; exchangeCity = card.exchangeCity ?? ""; createdAt = .now
	}
	var gradientColors: [String] { backgroundGradient.isEmpty ? [] : backgroundGradient.split(separator: ",").map(String.init) }
	var identityCard: IdentityCard {
		let opt: (String) -> String? = { $0.isEmpty ? nil : $0 }
		return IdentityCard(
			id: cardId, name: name, avatar: avatar, signature: signature,
			exchangeDate: Int64((exchangeDate.timeIntervalSince1970 * 1000).rounded()),
			cardStyle: cardStyle, backgroundGradient: gradientColors, backgroundImageUrl: nil,
			message: opt(message), contact: opt(contact), contactType: opt(contactType),
			residence: opt(residence), exchangeCity: opt(exchangeCity), exchangeLatitude: nil, exchangeLongitude: nil, webCardId: nil
		)
	}
}

struct ExchangedCardSnapshot: Identifiable {
	let id, cardId, name, avatar, signature, message, residence, exchangeCity: String
	let exchangeDate: Date, cardStyle: Int, gradientColors: [String]
	init(_ entity: ExchangedCardEntity) {
		id = entity.exchangeKey; cardId = entity.cardId; name = entity.name; avatar = entity.avatar; signature = entity.signature
		exchangeDate = entity.exchangeDate; cardStyle = entity.cardStyle; gradientColors = entity.gradientColors
		message = entity.message; residence = entity.residence; exchangeCity = entity.exchangeCity
	}
}
