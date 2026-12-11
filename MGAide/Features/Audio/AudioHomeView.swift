import SwiftUI

struct AudioHomeView: View {
	@EnvironmentObject private var appModel: AppModel
	@StateObject private var viewModel = AudioHomeViewModel()

	var body: some View {
		NavigationStack {
			List(viewModel.musicItems) { item in
				Button { viewModel.play(item: item) } label: {
					HStack(spacing: 12) {
						VStack(alignment: .leading, spacing: 4) {
							Text(item.title).font(.headline).lineLimit(1).marquee()
							Text(item.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).marquee()
						}
						Spacer()
						if viewModel.currentItem?.id == item.id {
							Image(systemName: viewModel.isPlaying ? "speaker.wave.2.fill" : "pause.circle").foregroundStyle(.blue)
						}
					}
				}.buttonStyle(.plain)
			}
			.themedPageBackground().navigationTitle("Audio")
			.toolbar { Button("Reload") { Task { await viewModel.load(using: appModel.apiClient) } } }
			.task { if viewModel.musicItems.isEmpty { await viewModel.load(using: appModel.apiClient) } }
			.onAppear { viewModel.bindAudioPlayer(appModel.audioPlayer) }
			.safeAreaInset(edge: .bottom, spacing: 8) {
				if let song = viewModel.currentItem {
					MiniPlayerView(song: song, isPlaying: viewModel.isPlaying, currentTime: viewModel.currentTime, duration: viewModel.duration,
						onPlayPause: viewModel.togglePlayPause, onNext: viewModel.playNext, onPrevious: viewModel.playPrevious,
						onSeek: viewModel.seek(to:), onExpand: { viewModel.isPlayerExpanded = true }).padding(.horizontal, 12)
				}
			}
			.fullScreenCover(isPresented: $viewModel.isPlayerExpanded) {
				if let song = viewModel.currentItem {
					FullScreenPlayerView(song: song, isPlaying: viewModel.isPlaying, currentTime: viewModel.currentTime, duration: viewModel.duration,
						lyrics: viewModel.lyrics, currentLyricIndex: viewModel.currentLyricIndex, onPlayPause: viewModel.togglePlayPause,
						onNext: viewModel.playNext, onPrevious: viewModel.playPrevious, onSeek: viewModel.seek(to:),
						playbackModeIconName: viewModel.playbackModeIconName, onTogglePlaybackMode: viewModel.togglePlaybackMode,
						onClose: { viewModel.isPlayerExpanded = false }, playlist: viewModel.musicItems,
						onSelectPlaylistItem: viewModel.play(item:), onMovePlaylistItem: viewModel.moveItem(from:to:),
						onSelectPlaybackMode: viewModel.setPlaybackMode)
				}
			}
		}
	}
}

#Preview { AudioHomeView().environmentObject(AppModel()) }
