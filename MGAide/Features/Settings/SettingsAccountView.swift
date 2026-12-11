import SwiftUI
import SwiftData
import AlertKit

struct SettingsAccountView: View {
	@Environment(\.modelContext) private var modelContext
	@Environment(\.dismiss) private var dismiss
	@State private var isLoggingOut = false
	@State private var logoutError: String?
	var body: some View {
		List {
			Section {
				Button(role: .destructive, action: logout) { Text(isLoggingOut ? "正在退出…" : "退出登录").frame(maxWidth: .infinity) }.disabled(isLoggingOut)
				if let logoutError { Text(logoutError).font(.footnote).foregroundStyle(.red) }
			}
		}.themedPageBackground().navigationTitle("账号").navigationBarTitleDisplayMode(.inline)
	}
	private func logout() {
		guard !isLoggingOut else { return }
		isLoggingOut = true; logoutError = nil
		Task { defer { isLoggingOut = false }
			do { try await APIClient.shared.logoutAndClearUserCache(in: modelContext); AlertKitAPI.present(title: "退出成功", icon: .done, style: .iOS17AppleMusic, haptic: .success); dismiss() }
			catch { logoutError = "退出失败：\(error.localizedDescription)。请检查网络后重试。" }
		}
	}
}
