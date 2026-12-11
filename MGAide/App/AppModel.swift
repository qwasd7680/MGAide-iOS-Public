import Foundation

final class AppModel: ObservableObject {
	let apiClient: APIClientProtocol
	let audioPlayer: AudioPlayerServiceProtocol
	let updateService: AppUpdateServiceProtocol
	let memorialDayService: MemorialDayServiceProtocol
	let liveMonitorService: LiveMonitorServiceProtocol
	let dynamicService: HanserDynamicServiceProtocol
	let trackCommentsService: TrackCommentsServiceProtocol
	@MainActor lazy var homePlayer = HomeViewModel(apiClient: apiClient, audioService: audioPlayer)

	init(
		apiClient: APIClientProtocol = APIClient(),
		audioPlayer: AudioPlayerServiceProtocol = AVAudioPlayerService.shared,
		updateService: AppUpdateServiceProtocol = GitHubAppUpdateService(),
		memorialDayService: MemorialDayServiceProtocol = MemorialDayService(),
		liveMonitorService: LiveMonitorServiceProtocol = LiveMonitorService(),
		trackCommentsService: TrackCommentsServiceProtocol = TrackCommentsService(),
		dynamicService: HanserDynamicServiceProtocol = HanserDynamicService()
	) {
		self.apiClient = apiClient
		self.audioPlayer = audioPlayer
		self.updateService = updateService
		self.memorialDayService = memorialDayService
		self.liveMonitorService = liveMonitorService
		self.trackCommentsService = trackCommentsService
		self.dynamicService = dynamicService
	}
}
