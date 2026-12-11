import SwiftUI

struct SettingsThemeView: View {
	@State private var themeMode = AppSettings.themeMode
	var body: some View {
		List {
			Section {
				ForEach(AppSettings.ThemeMode.allCases) { mode in
					Button { themeMode = mode; AppSettings.themeMode = mode } label: {
						HStack {
							Text(LocalizedStringKey(mode.title)).foregroundStyle(.primary); Spacer()
							if themeMode == mode { Image(systemName: "checkmark").foregroundStyle(.tint) }
						}
					}
				}
			} header: { Text("深色模式") } footer: { Text("选择应用的外观模式，「跟随系统」将随系统自动切换。") }
		}
		.themedPageBackground().navigationTitle("主题").navigationBarTitleDisplayMode(.inline)
	}
}
