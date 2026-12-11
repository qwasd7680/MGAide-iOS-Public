import XCTest
import SwiftUI
@testable import MGAide

final class UpdateScreenPreviewTests: XCTestCase {
    @MainActor
    func testCaptureUpdateLayouts() async throws {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = try XCTUnwrap(scenes.first)
        let previousKeyWindow = scene.windows.first { $0.isKeyWindow }
        for (name, scheme, size, service) in [
            ("current-light", ColorScheme.light, DynamicTypeSize.large, PreviewUpdateService.current),
            ("offline-dark-large", ColorScheme.dark, DynamicTypeSize.xxxLarge, PreviewUpdateService.offline),
            ("new-release-markdown", ColorScheme.light, DynamicTypeSize.large, PreviewUpdateService.newRelease)
        ] {
            let window = UIWindow(windowScene: scene)
            let root = NavigationStack {
                SettingsUpdateView()
            }
            .environmentObject(AppModel(updateService: service))
            .environment(\.colorScheme, scheme)
            .environment(\.dynamicTypeSize, size)
            let controller = UIHostingController(rootView: root)
            window.rootViewController = controller
            window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            try await Task.sleep(nanoseconds: 600_000_000)
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            let renderer = UIGraphicsImageRenderer(bounds: controller.view.bounds)
            let image = renderer.image { _ in
                controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        previousKeyWindow?.makeKeyAndVisible()
    }
}

private struct PreviewUpdateService: AppUpdateServiceProtocol {
    let outcome: Int
    static let current = Self(outcome: 0)
    static let offline = Self(outcome: 1)
    static let newRelease = Self(outcome: 2)
    func latestRelease() async throws -> AppRelease {
        if outcome == 1 { throw URLError(.notConnectedToInternet) }
        return AppRelease(version: outcome == 0 ? "8.5.001" : "8.6.1", notes: "## 更新说明\n\n- **贴图**：支持更多动态表情。\n- **歌词**：优化换行。\n\n1. 下载 IPA。\n2. 签名后安装。\n\n[发布页面](https://github.com/qwasd7680/MGAide_iOS_Releases/releases)", url: GitHubAppUpdateService.releasesURL)
    }
}
