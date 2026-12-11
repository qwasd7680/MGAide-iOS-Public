import SwiftUI
import OSLog

private let cardLogger = Logger(subsystem: "com.Maverick-Charmer.MGAide-Next", category: "CardExchange")

@MainActor
final class CardChangeViewModel: ObservableObject {
	@Published var isExchanging = false
	@Published var isAdvertising = false
	@Published var discoveredDeviceName: String?
	@Published var peerCard: IdentityCard?
	@Published var errorMessage: String?

	private var lastReceivedCardTime: Date?
	private let cardReceivedCooldown: TimeInterval = 3.0
	private let manager = BLEBusinessCardManager.shared

	func startTwoWayExchange(myCard: IdentityCard) {
		isExchanging = true
		peerCard = nil
		errorMessage = nil
		lastReceivedCardTime = nil

		manager.onPeerCardReceived = { [weak self] card in Task { @MainActor in self?.handleReceivedCard(card) } }
		manager.onDeviceDiscovered = { [weak self] name in Task { @MainActor in self?.discoveredDeviceName = name } }
		manager.onAdvertisingStarted = { [weak self] started in Task { @MainActor in self?.isAdvertising = started } }
		manager.onError = { [weak self] msg in Task { @MainActor in self?.errorMessage = msg; self?.isExchanging = false } }
		manager.twoWayExchange(myCard: myCard, autoExchange: true)
	}

	func stopAll() {
		manager.stopAll()
		isExchanging = false
		isAdvertising = false
		discoveredDeviceName = nil
	}

	private func handleReceivedCard(_ card: IdentityCard) {
		let now = Date()
		if let last = lastReceivedCardTime, now.timeIntervalSince(last) < cardReceivedCooldown {
			cardLogger.debug("[CardVM] ⏭️ 收到名片但冷却中: \(card.name)")
			return
		}
		lastReceivedCardTime = now
		peerCard = card
		isExchanging = false
	}
}
