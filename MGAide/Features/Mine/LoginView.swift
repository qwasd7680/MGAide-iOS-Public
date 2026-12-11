import SwiftUI
import SwiftData
import AlertKit

struct LoginView: View {
	@EnvironmentObject private var appModel: AppModel
	@Environment(\.modelContext) private var modelContext
	@Environment(\.dismiss) var dismiss

	@State private var account = ""
	@State private var password = ""
	@State private var isLoading = false
	@State private var errorMessage: String?

	var body: some View {
		GeometryReader { geo in
			ZStack {
				Color("DefaultThemeBackground").ignoresSafeArea(.all)
				ScrollView {
					VStack(spacing: 16) {
						Text("账号").font(.largeTitle).bold().foregroundColor(.primary)
							.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 10)
						TextField("", text: $account, prompt: Text("账号").foregroundColor(.primary))
							.padding().background(RoundedRectangle(cornerRadius: 20).fill(Color("TextField"))).padding(.horizontal)
						SecureField("", text: $password, prompt: Text("密码").foregroundColor(.primary))
							.padding().background(RoundedRectangle(cornerRadius: 20).fill(Color("TextField"))).padding(.horizontal)
						Text("请使用 毛怪俱乐部 账号登录")
							.font(.footnote).fontWeight(.light).foregroundColor(.secondary)
						Button(action: login) {
							Text(isLoading ? "登录中..." : "登录")
								.padding(.horizontal, 80).padding(.vertical, 10).foregroundColor(.white)
						}
						.disabled(isLoading)
						.background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color("DefaultButtonTheme")))
						if let errorMessage {
							Text(LocalizedStringKey(errorMessage)).font(.footnote).foregroundColor(.red).padding(.horizontal)
						}
					}
					.frame(maxWidth: min(max(geo.size.width - 32, 0), 460))
					.frame(maxWidth: .infinity)
				}
			}
		}
	}

	private func login() {
		guard !account.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !password.isEmpty else {
			errorMessage = "账号或密码不能为空"
			return
		}
		errorMessage = nil
		isLoading = true
		Task { @MainActor in
			defer { isLoading = false }
			do {
				_ = try await appModel.apiClient.loginAndPersistUserInfo(account: account, password: password, in: modelContext)
				AlertKitAPI.present(title: "登录成功", icon: .done, style: .iOS17AppleMusic, haptic: .success)
				dismiss()
			} catch {
				errorMessage = "登录失败：\(error.localizedDescription)"
			}
		}
	}
}
