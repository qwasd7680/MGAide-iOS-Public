import Foundation
import CoreBluetooth
import OSLog

private let radarBleLogger = Logger(subsystem: "com.Maverick-Charmer.MGAide-Next", category: "RadarBLE")

class BleRadarChannel: NSObject, CBCentralManagerDelegate, CBPeripheralManagerDelegate {
	private let serviceUUID = CBUUID(string: "0000A000-0000-1000-8000-00805F9B34FB")
	private var centralManager: CBCentralManager?
	private var peripheralManager: CBPeripheralManager?
	private var isRequested = false, isScanning = false, isAdvertising = false
	private var advertisePayload: String?

	var onStateChanged: ((RadarChannelState) -> Void)?
	var onDeviceDiscovered: ((String, String, String, Bool, Int) -> Void)?

	static func buildAdvertisePayload(uid: String, name: String, isAdmin: Bool, maxUTF8Bytes: Int = 26) -> String {
		let prefix = "\(uid)|", suffix = "|0|\(isAdmin ? "1" : "0")"
		let budget = max(0, maxUTF8Bytes - prefix.utf8.count - suffix.utf8.count)
		var shortName = "", used = 0
		for ch in name where ch != "|" {
			let len = ch.utf8.count
			if used + len > budget { break }
			shortName.append(ch); used += len
		}
		return "\(prefix)\(shortName)\(suffix)"
	}

	func start(uid: String, name: String, isAdmin: Bool) {
		isRequested = true; onStateChanged?(.starting)
		let newPayload = Self.buildAdvertisePayload(uid: uid, name: name, isAdmin: isAdmin)
		if advertisePayload != newPayload, isAdvertising { peripheralManager?.stopAdvertising(); isAdvertising = false }
		advertisePayload = newPayload
		if centralManager == nil { centralManager = CBCentralManager(delegate: self, queue: .main) }
		if peripheralManager == nil { peripheralManager = CBPeripheralManager(delegate: self, queue: .main) }
		if centralManager?.state == .poweredOn { startScanning() }
		if peripheralManager?.state == .poweredOn { startAdvertising() }
		reportState()
	}

	func stop() {
		isRequested = false; advertisePayload = nil; isScanning = false; isAdvertising = false
		centralManager?.stopScan(); peripheralManager?.stopAdvertising()
	}

	private func reportState() {
		guard isRequested else { return }
		switch centralManager?.state {
		case .poweredOn: onStateChanged?(isScanning ? .ready : .starting)
		case .poweredOff: onStateChanged?(.unavailable("蓝牙已关闭"))
		case .unauthorized: onStateChanged?(.unavailable("未获蓝牙权限"))
		case .unsupported: onStateChanged?(.unavailable("设备不支持蓝牙"))
		default: onStateChanged?(.starting)
		}
	}

	private func startScanning() {
		guard isRequested, !isScanning, let centralManager else { return }
		isScanning = true
		centralManager.scanForPeripherals(withServices: [serviceUUID], options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
		radarBleLogger.debug("[RadarBLE] 🔍 开始扫描")
	}

	private func startAdvertising() {
		guard isRequested, !isAdvertising, let payload = advertisePayload, let peripheralManager, !peripheralManager.isAdvertising else { return }
		isAdvertising = true
		peripheralManager.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [serviceUUID], CBAdvertisementDataLocalNameKey: payload])
		radarBleLogger.debug("[RadarBLE] 📡 开始广播: \(payload) (\(payload.utf8.count) bytes)")
	}

	func centralManagerDidUpdateState(_ central: CBCentralManager) {
		defer { reportState() }
		isScanning = false
		if central.state == .poweredOn { radarBleLogger.debug("[RadarBLE] ✅ CentralManager 就绪"); startScanning() }
		else { radarBleLogger.debug("[RadarBLE] ⚠️ CentralManager 状态: \(central.state.rawValue)") }
	}

	func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
		let raw = (advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data])?[serviceUUID]
		let info = raw.flatMap(BroadcastInfo.parse(from:)) ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String).flatMap(BroadcastInfo.parse(from:))
		guard let info, !info.uid.isEmpty else { return }
		onDeviceDiscovered?(info.uid, info.name, "", info.isAdmin, RSSI.intValue)
	}

	func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
		if peripheral.state == .poweredOn { radarBleLogger.debug("[RadarBLE] ✅ PeripheralManager 就绪"); startAdvertising() }
		else { isAdvertising = false; radarBleLogger.debug("[RadarBLE] ⚠️ PeripheralManager 状态: \(peripheral.state.rawValue)") }
	}

	func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
		if let error { radarBleLogger.debug("[RadarBLE] ❌ 广播失败: \(error.localizedDescription)"); isAdvertising = false }
		else { radarBleLogger.debug("[RadarBLE] ✅ 广播已启动") }
	}
}
