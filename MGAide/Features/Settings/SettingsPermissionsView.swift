import SwiftUI
import UIKit
import CoreLocation
import CoreBluetooth
import UserNotifications
import AVFoundation

struct SettingsPermissionsView: View {
	@Environment(\.scenePhase) private var scenePhase
	@State private var notificationStatus: UNAuthorizationStatus = .notDetermined
	@State private var locationStatus: CLAuthorizationStatus = .notDetermined
	@State private var bluetoothStatus: CBManagerAuthorization = .notDetermined
	@State private var hasCameraPermission = false

	var body: some View {
		List {
			Section {
				row("bell.badge.fill", .red, "通知", notificationText,
					notificationStatus == .authorized || notificationStatus == .provisional)
				row("location.fill", .blue, "定位", locationText,
					locationStatus == .authorizedWhenInUse || locationStatus == .authorizedAlways)
				row("antenna.radiowaves.left.and.right", .green, "蓝牙", bluetoothText,
					bluetoothStatus == .allowedAlways)
				row("camera.fill", .orange, "相机", hasCameraPermission ? "已授权" : "未授权", hasCameraPermission)
			} header: { Text("应用权限") }
			  footer: { Text("点击可跳转到系统设置进行修改。部分权限需在系统「设置 > 隐私与安全性」中手动开启。") }
		}
		.themedPageBackground()
		.navigationTitle("权限").navigationBarTitleDisplayMode(.inline)
		.onAppear(perform: refreshStatuses)
		.onChange(of: scenePhase) { _, phase in if phase == .active { refreshStatuses() } }
	}

	private func row(_ icon: String, _ color: Color, _ title: LocalizedStringKey, _ status: LocalizedStringKey, _ authorized: Bool) -> some View {
		HStack {
			SettingsRow(icon: icon, iconColor: color, title: title)
			Spacer()
			HStack(spacing: 4) {
				Circle().fill(authorized ? Color.green : Color.secondary).frame(width: 8, height: 8)
				Text(status).font(.system(size: 13)).foregroundStyle(.secondary)
			}
		}
		.contentShape(Rectangle())
		.onTapGesture {
			if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
		}
	}

	private func refreshStatuses() {
		UNUserNotificationCenter.current().getNotificationSettings { settings in
			DispatchQueue.main.async { notificationStatus = settings.authorizationStatus }
		}
		locationStatus = CLLocationManager().authorizationStatus
		bluetoothStatus = CBManager.authorization
		hasCameraPermission = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
	}

	private var notificationText: LocalizedStringKey {
		switch notificationStatus {
		case .authorized, .provisional, .ephemeral: "已授权"
		case .denied: "已拒绝"
		case .notDetermined: "未设置"
		@unknown default: "未知"
		}
	}
	private var locationText: LocalizedStringKey {
		switch locationStatus {
		case .authorizedAlways: "始终允许"
		case .authorizedWhenInUse: "使用时允许"
		case .denied: "已拒绝"
		case .restricted: "受限制"
		case .notDetermined: "未设置"
		@unknown default: "未知"
		}
	}
	private var bluetoothText: LocalizedStringKey {
		switch bluetoothStatus {
		case .allowedAlways: "已授权"
		case .denied: "已拒绝"
		case .restricted: "受限制"
		case .notDetermined: "未设置"
		@unknown default: "未知"
		}
	}
}
