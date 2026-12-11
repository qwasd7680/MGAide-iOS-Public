import Foundation

protocol AudioPlayerServiceProtocol: AnyObject {
	var onStateChange: ((Bool) -> Void)? { get set }
	var onProgress: ((Double, Double) -> Void)? { get set }
	var onItemDidFinish: (() -> Void)? { get set }
	
	@discardableResult
	func addObserver(
		onStateChange: ((Bool) -> Void)?,
		onProgress: ((Double, Double) -> Void)?,
		onItemDidFinish: (() -> Void)?
	) -> UUID
	func removeObserver(_ id: UUID)
	
	func play(item: MusicItem, sourceURL: URL)
	func play(url: URL)
	func pause()
	func resume()
	func seek(to seconds: Double)
	func stop()
	func updateNowPlaying(title: String, artist: String, duration: Double, artworkURL: URL?)
}


extension AudioPlayerServiceProtocol {
	func play(item: MusicItem, sourceURL: URL) {
		play(url: sourceURL)
	}
}
