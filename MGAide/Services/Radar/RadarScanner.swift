import Foundation

class RadarScanner {
	private let bleChannel = BleRadarChannel()
	private let udpChannel = UdpRadarChannel()
	private let nsdChannel = NsdRadarChannel()
	private var cachedScanResults: [String: RadarUser] = [:]
	private var rssiHistory: [String: [Int]] = [:]
	private var smoothedRssi: [String: Double] = [:]
	private var distanceHistory: [String: [(timestamp: TimeInterval, distance: Double)]] = [:]
	private var profileCache: [String: (name: String, avatarUrl: String)] = [:]
	private var profileCooldown: [String: Date] = [:]
	private var expirationTimer, profileTimer: Timer?
	private let syncQueue = DispatchQueue(label: "radar.scanner.sync", qos: .utility)
	private var sessionID = UUID()

	var onChannelStateChanged: ((RadarChannel, RadarChannelState) -> Void)?
	var onUserDiscovered: ((RadarUser) -> Void)?
	var onResultsUpdated: (([RadarUser]) -> Void)?

	func start(uid: String, name: String, isAdmin: Bool, greeting: String? = nil, lat: Double? = nil, lon: Double? = nil) {
		DiagnosticLogger.shared.record(.radarStarted)
		let session = UUID()
		sessionID = session

		let report: (RadarChannel, RadarChannelState) -> Void = { [weak self] channel, state in
			DispatchQueue.main.async {
				guard let self, self.sessionID == session else { return }
				let diagCh: DiagnosticChannel = channel == .ble ? .ble : (channel == .udp ? .udp : .nsd)
				let diagSt: DiagnosticState = state == .ready ? .ready : (state == .starting ? .starting : .unavailable)
				DiagnosticLogger.shared.record(.radarChannelState, level: diagSt == .unavailable ? .warning : .info, metadata: .init(channel: diagCh, state: diagSt))
				self.onChannelStateChanged?(channel, state)
			}
		}
		let onDiscover: (RadarChannel) -> (String, String, String, Bool, Int) -> Void = { [weak self] channel in
			{ uid, name, host, isAdmin, rssi in
				DispatchQueue.main.async {
					guard let self, self.sessionID == session else { return }
					if channel == .nsd { self.udpChannel.updatePeer(uid: uid, host: host) }
					self.handleDiscovery(uid: uid, name: name, host: host, isAdmin: isAdmin, rssi: rssi, channel: channel, session: session)
				}
			}
		}

		bleChannel.onStateChanged = { report(.ble, $0) }
		udpChannel.onStateChanged = { report(.udp, $0) }
		nsdChannel.onStateChanged = { report(.nsd, $0) }
		bleChannel.onDeviceDiscovered = onDiscover(.ble)
		udpChannel.onDeviceDiscovered = onDiscover(.udp)
		nsdChannel.onDeviceDiscovered = onDiscover(.nsd)

		bleChannel.start(uid: uid, name: name, isAdmin: isAdmin)
		udpChannel.start(uid: uid, name: name, isAdmin: isAdmin, greeting: greeting, lat: lat, lon: lon)
		nsdChannel.start(uid: uid, name: name, isAdmin: isAdmin, lat: lat, lon: lon, greeting: greeting)
		startTimers(session: session)
	}

	func stop() {
		sessionID = UUID()
		DiagnosticLogger.shared.record(.radarStopped)
		bleChannel.stop(); udpChannel.stop(); nsdChannel.stop()
		expirationTimer?.invalidate(); expirationTimer = nil
		profileTimer?.invalidate(); profileTimer = nil
		syncQueue.sync {
			cachedScanResults.removeAll(); rssiHistory.removeAll()
			smoothedRssi.removeAll(); distanceHistory.removeAll()
		}
	}

	func getUsers() -> [RadarUser] { syncQueue.sync { sortedUsers() } }

	private func sortedUsers() -> [RadarUser] {
		cachedScanResults.values.sorted { $0.distanceMeters < $1.distanceMeters }
	}

	private func publishResults(session: UUID) {
		let results = sortedUsers()
		DispatchQueue.main.async { [weak self] in
			guard let self, self.sessionID == session else { return }
			self.onResultsUpdated?(results)
		}
	}

	private func handleDiscovery(uid: String, name: String, host: String, isAdmin: Bool, rssi: Int, channel: RadarChannel, session: UUID) {
		syncQueue.async { [weak self] in
			guard let self, uid != (UserDefaults.standard.string(forKey: "radar.myUid") ?? "") else { return }
			let smoothed: Double, distance: Double, trend: RadarTrend
			if channel == .ble {
				let median = self.medianFilter(deviceId: uid, rssi: rssi)
				smoothed = self.emaSmooth(deviceId: uid, median: median)
				distance = min(max(pow(10.0, (-55.0 - smoothed) / 25.0) * 0.5, 0.3), 50.0)
				trend = self.computeTrend(deviceId: uid, currentDistance: distance)
			} else {
				smoothed = Double(rssi); distance = 0.0; trend = .steady
			}

			let now = Date()
			if var existing = self.cachedScanResults[uid] {
				if !existing.technologies.contains(channel) { existing.technologies.append(channel) }
				existing.lastSeenAt = now
				if channel == .ble { existing.rssi = Int(smoothed); existing.distanceMeters = distance; existing.trend = trend }
				if !host.isEmpty { existing.hostAddress = host }
				if let profile = self.profileCache[uid] { existing.name = profile.name; existing.avatarUrl = profile.avatarUrl }
				self.cachedScanResults[uid] = existing
			} else {
				let profile = self.profileCache[uid]
				let user = RadarUser(
					deviceId: uid, name: profile?.name ?? name, avatarUrl: profile?.avatarUrl ?? "",
					distanceMeters: distance, distanceText: channel != .ble ? "同网络" : "",
					technologies: [channel], rssi: Int(smoothed), isAdmin: isAdmin, lastSeenAt: now,
					trend: trend, greeting: nil, hostAddress: host.isEmpty ? nil : host
				)
				self.cachedScanResults[uid] = user
				DispatchQueue.main.async {
					guard self.sessionID == session else { return }
					self.onUserDiscovered?(user)
				}
			}
			self.publishResults(session: session)
		}
	}

	private func startTimers(session: UUID) {
		expirationTimer?.invalidate()
		expirationTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
			guard let self else { return }
			let now = Date()
			self.syncQueue.async {
				guard self.sessionID == session else { return }
				let before = self.cachedScanResults.count
				self.cachedScanResults = self.cachedScanResults.filter { now.timeIntervalSince($0.value.lastSeenAt) <= 15.0 }
				if self.cachedScanResults.count != before { self.publishResults(session: session) }
			}
		}
		profileTimer?.invalidate()
		profileTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
			guard let self else { return }
			for uid in self.syncQueue.sync(execute: { Array(self.cachedScanResults.keys) }) { self.fetchProfile(uid: uid, session: session) }
		}
	}

	private func fetchProfile(uid: String, session: UUID) {
		let shouldFetch: Bool = syncQueue.sync {
			guard sessionID == session else { return false }
			if let cooldown = profileCooldown[uid], Date().timeIntervalSince(cooldown) < 60 { return false }
			profileCooldown[uid] = Date()
			return true
		}
		guard shouldFetch,
			  let encoded = uid.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
			  let url = URL(string: "https://2550505.com/post/user/list?uid=\(encoded)&page=1&size=1") else { return }
		var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
		request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

		URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
			guard let self, let data, error == nil else { return }
			if (response as? HTTPURLResponse)?.statusCode == 403 {
				self.syncQueue.async { self.profileCooldown[uid] = Date() }; return
			}
			guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
				  let user = (json["list"] as? [[String: Any]])?.first?["user"] as? [String: Any] else { return }
			let nickname = user["nickname"] as? String ?? ""
			var avatar = user["avatar"] as? String ?? ""
			if !avatar.isEmpty && !avatar.hasPrefix("http") { avatar = "https://2550505.com\(avatar)" }
			self.syncQueue.async {
				guard self.sessionID == session else { return }
				self.profileCache[uid] = (name: nickname, avatarUrl: avatar)
				if var existing = self.cachedScanResults[uid] {
					if !nickname.isEmpty { existing.name = nickname }
					existing.avatarUrl = avatar
					self.cachedScanResults[uid] = existing
					self.publishResults(session: session)
				}
			}
		}.resume()
	}

	private func medianFilter(deviceId: String, rssi: Int) -> Int {
		var h = (rssiHistory[deviceId] ?? []) + [rssi]
		if h.count > 5 { h.removeFirst() }
		rssiHistory[deviceId] = h
		return h.sorted()[h.count / 2]
	}

	private func emaSmooth(deviceId: String, median: Int) -> Double {
		let ema = smoothedRssi[deviceId].map { $0 * 0.7 + Double(median) * 0.3 } ?? Double(median)
		smoothedRssi[deviceId] = ema
		return ema
	}

	private func computeTrend(deviceId: String, currentDistance: Double) -> RadarTrend {
		let now = Date().timeIntervalSince1970 * 1000
		var h = (distanceHistory[deviceId] ?? []) + [(now, currentDistance)]
		if h.count > 30 { h.removeFirst() }
		distanceHistory[deviceId] = h
		guard let old = h.first(where: { now - $0.timestamp >= 4000 }) else { return .steady }
		let delta = old.distance - currentDistance
		return abs(delta) < 0.3 ? .steady : (delta > 0 ? .approaching : .receding)
	}
}
