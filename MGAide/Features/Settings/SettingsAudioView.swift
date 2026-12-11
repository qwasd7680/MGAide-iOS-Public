import SwiftUI

struct SettingsAudioView: View {
	@ObservedObject private var blockSettings = AppSettings.audioBlocking
	@AppStorage("mgaide.karaokeLyricsEnabled") private var karaokeEnabled = true
	@State private var listeningStats = AppSettings.listeningStatsEnabled
	@State private var flowingBackground = AppSettings.flowingBackgroundEnabled
	@State private var namingMode = AppSettings.downloadNamingMode
	@State private var showNamingSheet = false

	var body: some View {
		List {
			Section {
				toggleRow("逐字歌词", "随播放进度逐字高亮，普通歌词使用估算时间", isOn: $karaokeEnabled)
				toggleRow("听歌统计", "关闭后不记录听歌统计与听歌记录", isOn: $listeningStats)
					.onChange(of: listeningStats) { _, v in AppSettings.listeningStatsEnabled = v }
				toggleRow("流光背景", "开启后播放界面使用取色流光背景", isOn: $flowingBackground)
					.onChange(of: flowingBackground) { _, v in AppSettings.flowingBackgroundEnabled = v }
			}
			Section("屏蔽") {
				NavigationLink { SettingsBlockedArtistsView() } label: {
					VStack(alignment: .leading, spacing: 2) {
						Text("屏蔽歌手")
						Text(LocalizedStringKey(blockSettings.summary)).font(.caption).foregroundStyle(.secondary)
					}
				}
				toggleRow("屏蔽伴奏", "开启后屏蔽歌名或标签带「伴奏」的歌曲",
						  isOn: Binding(get: { blockSettings.filter.blockAccompaniment }, set: blockSettings.setBlockAccompaniment))
			}
			Section("下载") {
				NavigationLink("离线音乐") { SettingsSongCacheView() }
				Button { showNamingSheet = true } label: {
					HStack {
						Text("歌曲下载命名").foregroundStyle(.primary)
						Spacer()
						Text(LocalizedStringKey(namingMode.title)).foregroundStyle(.secondary)
						Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary)
					}
				}
			}
		}
		.themedPageBackground().navigationTitle("音频").navigationBarTitleDisplayMode(.inline)
		.confirmationDialog("歌曲下载命名", isPresented: $showNamingSheet, titleVisibility: .visible) {
			ForEach(AppSettings.DownloadNamingMode.allCases) { mode in
				Button(LocalizedStringKey(mode.title)) { namingMode = mode; AppSettings.downloadNamingMode = mode }
			}
			Button("取消", role: .cancel) {}
		}
	}

	private func toggleRow(_ title: LocalizedStringKey, _ subtitle: LocalizedStringKey, isOn: Binding<Bool>) -> some View {
		Toggle(isOn: isOn) {
			VStack(alignment: .leading, spacing: 2) { Text(title); Text(subtitle).font(.caption).foregroundStyle(.secondary) }
		}
	}
}
