import SwiftUI
import SwiftData

@main
struct MGAideiOSApp: App {
	@StateObject private var appModel = AppModel()
	@Environment(\.scenePhase) private var scenePhase

	init() {
		DiagnosticLogger.shared.record(.appLaunched)
	}

	var body: some Scene {
		WindowGroup {
			AppRootView()
				.environmentObject(appModel)
				.onChange(of: scenePhase) { _, phase in
					if phase == .active { DiagnosticLogger.shared.record(.appActive) }
					if phase == .background { DiagnosticLogger.shared.record(.appBackground) }
				}
				.onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
					DiagnosticLogger.shared.record(.memoryWarning, level: .warning)
				}
				.onAppear {
					// 流光背景 shader 后台预热，避免首次打开播放页时才编译造成卡顿
					FlowingBackgroundRenderer.warmUp()
				}
		}
		.modelContainer(for: [UserInfoEntity.self, FavoriteMusicEntity.self, BusinessCardProfileEntity.self, ExchangedCardEntity.self, RadarCaptureRecordEntity.self])
	}
}
