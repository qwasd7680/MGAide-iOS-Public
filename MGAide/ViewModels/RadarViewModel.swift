import Foundation
import CoreLocation
import SwiftData
import UIKit

@MainActor
class RadarViewModel: NSObject, ObservableObject, CLLocationManagerDelegate {
	@Published var channelStates: [RadarChannel: RadarChannelState] = [:]
	@Published var feedback: String?
	@Published var profileReady = false
	@Published var isScanning = false
	@Published var discoveredUsers: [RadarUser] = []
	@Published var chatMessages: [String: [ChatMessage]] = [:]
	@Published var chatState: RadarChannelState = .unavailable("雷达未开启")
	@Published var selectedUser: RadarUser?
	@Published var showChat = false
	@Published var locationAuthorized = false

	let scanner = RadarScanner(), chat = RadarChat()
	private let locationManager = CLLocationManager()
	private var refreshTimer: Timer?
	private(set) var currentLocation: CLLocation?

	var myUid: String {
		get { UserDefaults.standard.string(forKey: "radar.myUid") ?? "" }
		set { UserDefaults.standard.set(newValue, forKey: "radar.myUid") }
	}
	var myName: String {
		get { UserDefaults.standard.string(forKey: "radar.myName") ?? "" }
		set { UserDefaults.standard.set(newValue, forKey: "radar.myName") }
	}

	override init() {
		super.init()
		chatMessages = chat.getAllMessages()
		locationManager.delegate = self; locationManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
		locationManager.requestWhenInUseAuthorization()
		scanner.onUserDiscovered = { _ in UINotificationFeedbackGenerator().notificationOccurred(.success) }
		scanner.onResultsUpdated = { [weak self] u in guard let self, self.isScanning else { return }; self.discoveredUsers = u }
		scanner.onChannelStateChanged = { [weak self] ch, st in guard let self, self.isScanning else { return }; self.channelStates[ch] = st }
		chat.onMessageReceived = { [weak self] uid, _ in guard let self else { return }; self.chatMessages[uid] = self.chat.getMessages(for: uid) }
		chat.onError = { [weak self] in self?.feedback = $0 }
		chat.onStateChanged = { [weak self] in self?.chatState = $0 }
	}

	func startScanning() {
		guard !isScanning, !myUid.isEmpty else { return }
		UserDefaults.standard.set(myUid, forKey: "radar.myUid"); UserDefaults.standard.set(myName, forKey: "radar.myName")
		isScanning = true; channelStates = [.ble: .starting, .udp: .starting, .nsd: .starting]; chatState = .starting
		scanner.start(uid: myUid, name: myName, isAdmin: false, lat: currentLocation?.coordinate.latitude, lon: currentLocation?.coordinate.longitude)
		chat.start(uid: myUid, name: myName)
		refreshTimer?.invalidate()
		refreshTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
			Task { @MainActor [weak self] in guard let self, self.isScanning else { return }; self.discoveredUsers = self.scanner.getUsers() }
		}
	}

	func stopScanning() {
		guard isScanning else { return }
		isScanning = false; channelStates = [:]; discoveredUsers = []
		scanner.stop(); chat.stop(); locationManager.stopUpdatingLocation()
		chatState = .unavailable("雷达未开启"); refreshTimer?.invalidate(); refreshTimer = nil
	}

	deinit { refreshTimer?.invalidate(); locationManager.stopUpdatingLocation(); scanner.stop() }

	func host(for user: RadarUser) -> String? {
		[discoveredUsers.first(where: { $0.deviceId == user.deviceId })?.hostAddress, user.hostAddress]
			.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
	}

	private func withHost(for user: RadarUser, completion: (Bool) -> Void, _ action: (String) -> Void) {
		guard let host = host(for: user) else { feedback = "尚未获取对方局域网地址"; completion(false); return }
		action(host)
	}
	func sendMessage(_ text: String, to user: RadarUser, completion: @escaping (Bool) -> Void = { _ in }) {
		withHost(for: user, completion: completion) { chat.send(peerHost: $0, text: text, peerUid: user.deviceId, completion: completion) }
	}
	func sendFile(_ url: URL, to user: RadarUser, completion: @escaping (Bool) -> Void) {
		withHost(for: user, completion: completion) { chat.sendFile(url, peerHost: $0, peerUid: user.deviceId, completion: completion) }
	}
	func getMessages(for peerUid: String) -> [ChatMessage] { chatMessages[peerUid] ?? [] }

	func captureUser(_ user: RadarUser, in context: ModelContext) {
		let record = RadarCaptureRecordEntity(uid: user.deviceId, name: user.name, capturedAt: Date(), city: nil,
											  latitude: currentLocation?.coordinate.latitude, longitude: currentLocation?.coordinate.longitude, greeting: user.greeting)
		context.insert(record)
		do { try context.save(); feedback = "已保存到发现记录" }
		catch { context.delete(record); feedback = "保存失败：\(error.localizedDescription)" }
	}

	func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
		locationAuthorized = manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways
		if locationAuthorized { manager.startUpdatingLocation() }
	}
	func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) { currentLocation = locations.last }
	func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
