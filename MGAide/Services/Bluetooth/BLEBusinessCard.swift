import Foundation
import CoreBluetooth

struct CardServiceUUID {
	static let advertise16 = CBUUID(string: "A000")
	static let advertise = CBUUID(string: "0000a000-0000-1000-8000-00805f9b34fb")
	static let service = CBUUID(string: "0000a001-0000-1000-8000-00805f9b34fb")
	static let characteristic = CBUUID(string: "0000a002-0000-1000-8000-00805f9b34fb")
	static let manufacturerDataPrefix: UInt16 = 0xA001
}

struct IdentityCard: Codable, Equatable {
	let id, name, avatar, signature: String
	let exchangeDate: Int64
	let cardStyle: Int?
	let backgroundGradient: [String]?
	let backgroundImageUrl, message, contact, contactType, residence, exchangeCity: String?
	let exchangeLatitude, exchangeLongitude: Double?
	let webCardId: String?

	func toJSONData() -> Data? {
		let trimmed = IdentityCard(
			id: id, name: name, avatar: avatar.count > 1000 ? "" : avatar, signature: signature,
			exchangeDate: exchangeDate, cardStyle: cardStyle, backgroundGradient: backgroundGradient,
			backgroundImageUrl: backgroundImageUrl, message: message.map { String($0.prefix(10)) },
			contact: contact, contactType: contactType, residence: residence, exchangeCity: exchangeCity,
			exchangeLatitude: exchangeLatitude, exchangeLongitude: exchangeLongitude, webCardId: webCardId
		)
		return try? JSONEncoder().encode(trimmed)
	}

	func toJSONString() -> String? { toJSONData().flatMap { String(data: $0, encoding: .utf8) } }
	static func fromJSONString(_ json: String) -> IdentityCard? {
		json.data(using: .utf8).flatMap { try? JSONDecoder().decode(IdentityCard.self, from: $0) }
	}
}

struct BroadcastInfo {
	let uid, name: String
	let isConfirmed, isAdmin: Bool

	static func parse(from data: Data) -> BroadcastInfo? { String(data: data, encoding: .utf8).flatMap(parse(from:)) }

	static func parse(from str: String) -> BroadcastInfo? {
		let parts = str.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false)
		guard parts.count >= 4, !parts[0].isEmpty else { return nil }
		return BroadcastInfo(uid: String(parts[0]), name: String(parts[1]), isConfirmed: parts[2] == "1", isAdmin: parts[3] == "1")
	}

	static func encode(uid: String, name: String, confirmed: Bool, admin: Bool) -> Data? {
		"\(uid)|\(name)|\(confirmed ? "1" : "0")|\(admin ? "1" : "0")".data(using: .utf8)
	}
}

struct CardPacket {
	static let lengthHeaderSize = 4
	static let maxPayloadSize = 262_144

	static func pack(_ jsonBytes: Data) -> Data {
		var length = UInt32(jsonBytes.count).bigEndian
		var packet = Data(bytes: &length, count: lengthHeaderSize)
		packet.append(jsonBytes)
		return packet
	}

	static func tryParse(from buffer: Data) -> (json: String, remaining: Data)? {
		guard buffer.count >= lengthHeaderSize else { return nil }
		let jsonLength = Int(buffer.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.bigEndian)
		guard jsonLength > 0, jsonLength <= maxPayloadSize else { return nil }
		let totalNeeded = jsonLength + lengthHeaderSize
		guard buffer.count >= totalNeeded else { return nil }
		let jsonData = buffer.subdata(in: lengthHeaderSize..<totalNeeded)
		let remaining = totalNeeded < buffer.count ? buffer.subdata(in: totalNeeded..<buffer.count) : Data()
		guard let json = String(data: jsonData, encoding: .utf8) else { return nil }
		return (json, remaining)
	}

	static func looksLikeRawJSON(_ data: Data) -> Bool {
		guard let first = data.first(where: { $0 != 0x20 && $0 != 0x09 && $0 != 0x0A && $0 != 0x0D }) else { return false }
		if first == 0x7B || first == 0x5B { return true }
		if first == 0x43, let idx = data.firstIndex(of: first), data.count - idx >= 4 {
			return data[idx..<(idx + 4)].elementsEqual("CMD:".utf8)
		}
		return false
	}
}

// MARK: - PeripheralManager (GATT Server)

final class CardPeripheralManager: NSObject, CBPeripheralManagerDelegate {
	private var peripheralManager: CBPeripheralManager!
	private var myCardData: Data?
	private var shortUid = ""
	private var characteristic: CBMutableCharacteristic?
	private var isServiceAdded = false
	private var incomingBuffers: [String: Data] = [:]
	private var pendingCommandResponse: String?
	private var lastCardReceivedTime: Date?
	private var advertiseRefreshTimer: Timer?
	var onCardReceived: ((IdentityCard) -> Void)?
	var onStateChange: ((Bool) -> Void)?

	override init() {
		super.init()
		peripheralManager = CBPeripheralManager(delegate: self, queue: .main)
	}

	func startAdvertising(shortUid: String, cardData: Data?) {
		self.shortUid = shortUid
		myCardData = cardData
		if peripheralManager.state == .poweredOn { addServiceIfNeeded() }
		advertiseRefreshTimer?.invalidate()
		advertiseRefreshTimer = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { [weak self] _ in
			guard let self, self.peripheralManager.isAdvertising else { return }
			self.peripheralManager.stopAdvertising()
			self.startAdvertisingData()
		}
	}

	func stopAdvertising() {
		advertiseRefreshTimer?.invalidate(); advertiseRefreshTimer = nil
		peripheralManager.stopAdvertising()
		incomingBuffers.removeAll(); pendingCommandResponse = nil
		onStateChange?(false)
	}

	func releaseService() {
		myCardData = nil; stopAdvertising()
		if peripheralManager.state == .poweredOn { peripheralManager.removeAllServices() }
		characteristic = nil; isServiceAdded = false
	}

	private func addServiceIfNeeded() {
		guard !isServiceAdded else { startAdvertisingData(); return }
		let char = CBMutableCharacteristic(
			type: CardServiceUUID.characteristic,
			properties: [.read, .write, .writeWithoutResponse, .notify],
			value: nil, permissions: [.readable, .writeable]
		)
		characteristic = char
		let service = CBMutableService(type: CardServiceUUID.service, primary: true)
		service.characteristics = [char]
		peripheralManager.add(service)
	}

	private func startAdvertisingData() {
		guard !peripheralManager.isAdvertising else { return }
		peripheralManager.startAdvertising([
			CBAdvertisementDataServiceUUIDsKey: [CardServiceUUID.advertise],
			CBAdvertisementDataLocalNameKey: "\(shortUid)||0|0"
		])
		onStateChange?(true)
	}

	private func processIncomingData(_ data: String) {
		if data.hasPrefix("CMD:") {
			let parts = String(data.dropFirst(4)).components(separatedBy: "|")
			if parts.first == "LOCK" { pendingCommandResponse = "CMD:LOCK_ACK|\(parts.count > 1 ? parts[1] : "")" }
			else if parts.first == "UNLOCK" { pendingCommandResponse = nil }
			return
		}
		let now = Date()
		if let last = lastCardReceivedTime, now.timeIntervalSince(last) < 3.0 { return }
		lastCardReceivedTime = now
		if let card = IdentityCard.fromJSONString(data) {
			DiagnosticLogger.shared.record(.bluetoothCardReceived); onCardReceived?(card)
		} else { DiagnosticLogger.shared.record(.bluetoothFailed, level: .warning) }
	}

	private func respondRead(_ request: CBATTRequest, with data: Data, peripheral: CBPeripheralManager) {
		guard request.offset <= data.count else { peripheral.respond(to: request, withResult: .invalidOffset); return }
		request.value = data.subdata(in: request.offset..<data.count)
		peripheral.respond(to: request, withResult: .success)
	}

	func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
		DiagnosticLogger.shared.record(.bluetoothState, metadata: .init(reasonCode: peripheral.state.rawValue))
		if peripheral.state == .poweredOn, myCardData != nil, !peripheral.isAdvertising { addServiceIfNeeded() }
		else if peripheral.state == .poweredOff { isServiceAdded = false; stopAdvertising() }
	}

	func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
		guard myCardData != nil, characteristic != nil else { return }
		if let error { DiagnosticLogger.shared.record(.bluetoothFailed, level: .error, metadata: .init(error: error)); return }
		isServiceAdded = true
		startAdvertisingData()
	}

	func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
		for request in requests {
			guard let value = request.value else { continue }
			let centralId = request.central.identifier.uuidString
			var buffer = incomingBuffers[centralId] ?? Data()
			buffer.append(value)

			if let (json, remaining) = CardPacket.tryParse(from: buffer) {
				incomingBuffers[centralId] = remaining.isEmpty ? nil : remaining
				processIncomingData(json)
			} else if CardPacket.looksLikeRawJSON(buffer) {
				if let str = String(data: buffer, encoding: .utf8) {
					if str.hasPrefix("CMD:") || (try? JSONSerialization.jsonObject(with: buffer)) is [String: Any] {
						processIncomingData(str)
						incomingBuffers[centralId] = nil
					} else { incomingBuffers[centralId] = buffer }
				} else { incomingBuffers[centralId] = nil }
			} else {
				incomingBuffers[centralId] = buffer.count <= CardPacket.maxPayloadSize ? buffer : nil
			}
			peripheral.respond(to: request, withResult: .success)
		}
	}

	func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
		guard request.characteristic.uuid == CardServiceUUID.characteristic else {
			peripheral.respond(to: request, withResult: .requestNotSupported); return
		}
		if let cmd = pendingCommandResponse, let cmdData = cmd.data(using: .utf8) {
			pendingCommandResponse = nil
			respondRead(request, with: cmdData, peripheral: peripheral)
			return
		}
		guard let jsonData = myCardData else { peripheral.respond(to: request, withResult: .unlikelyError); return }
		respondRead(request, with: jsonData, peripheral: peripheral)
	}

	func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didSubscribeTo characteristic: CBCharacteristic) {
		guard let char = self.characteristic, let data = myCardData else { return }
		peripheralManager.updateValue(data, for: char, onSubscribedCentrals: [central])
	}

	func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
		if let error { DiagnosticLogger.shared.record(.bluetoothFailed, level: .error, metadata: .init(error: error)); onStateChange?(false) }
		else { DiagnosticLogger.shared.record(.bluetoothAdvertising) }
	}
}

// MARK: - CentralManager (GATT Client)

final class CardCentralManager: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
	private var centralManager: CBCentralManager!
	private var connectedPeripheral: CBPeripheral?
	private var targetCharacteristic: CBCharacteristic?
	private var myCardData: Data?
	private var pendingWriteChunks: Data?
	private var writeChunkOffset = 0
	var sentDevices: Set<String> = []
	private(set) var autoExchangeActive = false
	var onDeviceDiscovered: ((String, BroadcastInfo?) -> Void)?
	var onError: ((String) -> Void)?
	var onPeerCardReceived: ((IdentityCard) -> Void)?

	override init() {
		super.init()
		centralManager = CBCentralManager(delegate: self, queue: .main)
	}

	func startScanning(cardData: Data?) {
		myCardData = cardData
		autoExchangeActive = true
		if centralManager.state == .poweredOn { resumeScanning() }
	}

	func stopScanning() { autoExchangeActive = false; centralManager.stopScan() }
	func disconnect() { if let p = connectedPeripheral { centralManager.cancelPeripheralConnection(p) } }

	private func resumeScanning() {
		guard centralManager.state == .poweredOn else { return }
		centralManager.scanForPeripherals(withServices: [CardServiceUUID.advertise], options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
	}

	private func chunkSize(for peripheral: CBPeripheral) -> Int { max(peripheral.maximumWriteValueLength(for: .withResponse) - 3, 20) }

	private func writeNextChunk() {
		guard let peripheral = connectedPeripheral, let char = targetCharacteristic, let chunks = pendingWriteChunks else { return }
		guard writeChunkOffset < chunks.count else {
			pendingWriteChunks = nil
			peripheral.readValue(for: char)
			return
		}
		let end = min(writeChunkOffset + chunkSize(for: peripheral), chunks.count)
		peripheral.writeValue(chunks.subdata(in: writeChunkOffset..<end), for: char, type: .withResponse)
	}

	private func writeCardIfPossible() {
		guard let peripheral = connectedPeripheral, let char = targetCharacteristic, let jsonData = myCardData else { return }
		let deviceId = peripheral.identifier.uuidString
		guard !sentDevices.contains(deviceId) else { return }
		sentDevices.insert(deviceId)
		let packet = CardPacket.pack(jsonData)
		if packet.count <= chunkSize(for: peripheral) {
			peripheral.writeValue(packet, for: char, type: .withResponse)
		} else {
			pendingWriteChunks = packet
			writeChunkOffset = 0
			writeNextChunk()
		}
	}

	private func parseBroadcastInfo(from ad: [String: Any]) -> BroadcastInfo? {
		if let dict = ad[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data], let raw = dict[CardServiceUUID.advertise],
		   let info = BroadcastInfo.parse(from: raw) { return info }
		if let mfg = ad[CBAdvertisementDataManufacturerDataKey] as? Data, mfg.count > 2,
		   (UInt16(mfg[0]) << 8 | UInt16(mfg[1])) == CardServiceUUID.manufacturerDataPrefix,
		   let info = BroadcastInfo.parse(from: mfg.subdata(in: 2..<mfg.count)) { return info }
		if let localName = ad[CBAdvertisementDataLocalNameKey] as? String { return BroadcastInfo.parse(from: localName) }
		return nil
	}

	private func resetAndResumeIfActive() {
		connectedPeripheral = nil; targetCharacteristic = nil; pendingWriteChunks = nil
		guard autoExchangeActive else { return }
		DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
			guard let self, self.autoExchangeActive else { return }
			self.resumeScanning()
		}
	}

	func centralManagerDidUpdateState(_ central: CBCentralManager) {
		DiagnosticLogger.shared.record(.bluetoothState, metadata: .init(reasonCode: central.state.rawValue))
		if central.state == .poweredOn, autoExchangeActive { resumeScanning() }
		else if central.state == .poweredOff { onError?("蓝牙已关闭") }
		else if central.state == .unauthorized { onError?("蓝牙权限未开启") }
	}

	func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
		let info = parseBroadcastInfo(from: advertisementData)
		onDeviceDiscovered?(peripheral.name ?? "未知", info)
		guard info != nil, !sentDevices.contains(peripheral.identifier.uuidString) else { return }
		centralManager.stopScan()
		connectedPeripheral = peripheral
		peripheral.delegate = self
		central.connect(peripheral, options: nil)
	}

	func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
		DiagnosticLogger.shared.record(.bluetoothConnected)
		peripheral.discoverServices([CardServiceUUID.service])
	}

	func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
		DiagnosticLogger.shared.record(.bluetoothFailed, level: .error, metadata: .init(error: error))
		onError?("连接失败: \(error?.localizedDescription ?? "")")
		resetAndResumeIfActive()
	}

	func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
		DiagnosticLogger.shared.record(.bluetoothDisconnected, level: error == nil ? .info : .warning, metadata: .init(error: error))
		resetAndResumeIfActive()
	}

	func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
		guard let service = peripheral.services?.first(where: { $0.uuid == CardServiceUUID.service }) else {
			centralManager.cancelPeripheralConnection(peripheral); return
		}
		peripheral.discoverCharacteristics([CardServiceUUID.characteristic], for: service)
	}

	func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
		guard let char = service.characteristics?.first(where: { $0.uuid == CardServiceUUID.characteristic }) else { return }
		targetCharacteristic = char
		writeCardIfPossible()
	}

	func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
		if let error {
			sentDevices.remove(peripheral.identifier.uuidString)
			DiagnosticLogger.shared.record(.bluetoothFailed, level: .error, metadata: .init(error: error))
			onError?("写入失败: \(error.localizedDescription)")
			pendingWriteChunks = nil
			return
		}
		if let chunks = pendingWriteChunks {
			writeChunkOffset = min(writeChunkOffset + chunkSize(for: peripheral), chunks.count)
			writeNextChunk()
			return
		}
		peripheral.readValue(for: characteristic)
	}

	func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
		if let error {
			DiagnosticLogger.shared.record(.bluetoothFailed, level: .error, metadata: .init(error: error))
			onError?("读取失败: \(error.localizedDescription)"); return
		}
		guard let value = characteristic.value, !value.isEmpty else { onError?("读取到空数据"); return }
		if let (json, _) = CardPacket.tryParse(from: value) {
			if let card = IdentityCard.fromJSONString(json) {
				DiagnosticLogger.shared.record(.bluetoothCardReceived); onPeerCardReceived?(card)
			} else { onError?("回传数据解析失败") }
		} else if CardPacket.looksLikeRawJSON(value), let json = String(data: value, encoding: .utf8), let card = IdentityCard.fromJSONString(json) {
			DiagnosticLogger.shared.record(.bluetoothCardReceived); onPeerCardReceived?(card)
		} else {
			// CoreBluetooth handles long ATT Blob Reads internally; re-issuing readValue() restarts at offset 0.
			onError?("回传数据不完整或格式无效"); disconnect(); return
		}
		DiagnosticLogger.shared.record(.bluetoothCardSent)
		disconnect()
	}
}

// MARK: - 双向交换管理器

final class BLEBusinessCardManager {
	static let shared = BLEBusinessCardManager()
	private(set) var isSessionActive = false
	private var peripheral: CardPeripheralManager?
	private var central: CardCentralManager?
	var onPeerCardReceived: ((IdentityCard) -> Void)?
	var onDeviceDiscovered: ((String) -> Void)?
	var onError: ((String) -> Void)?
	var onAdvertisingStarted: ((Bool) -> Void)?

	private init() {}

	func twoWayExchange(myCard: IdentityCard, autoExchange: Bool = false) {
		isSessionActive = true
		let cardData = myCard.toJSONData()
		let shortUid = String(myCard.id.filter { $0.isLetter || $0.isNumber }.prefix(6))
		let p = peripheral ?? CardPeripheralManager(); peripheral = p
		p.onCardReceived = { [weak self] in self?.onPeerCardReceived?($0) }
		p.onStateChange = { [weak self] in self?.onAdvertisingStarted?($0) }
		p.startAdvertising(shortUid: shortUid, cardData: cardData)

		guard autoExchange else { return }
		let c = central ?? CardCentralManager(); central = c
		c.onDeviceDiscovered = { [weak self] name, info in self?.onDeviceDiscovered?(info?.name ?? name) }
		c.onPeerCardReceived = { [weak self] in self?.onPeerCardReceived?($0) }
		c.onError = { [weak self] in self?.onError?($0) }
		c.startScanning(cardData: cardData)
	}

	func stopAll() {
		isSessionActive = false
		peripheral?.releaseService()
		central?.stopScanning(); central?.disconnect(); central?.sentDevices.removeAll()
	}
}
