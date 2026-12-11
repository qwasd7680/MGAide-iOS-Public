import Foundation

@MainActor
final class AppUpdateViewModel: ObservableObject {
	enum State: Equatable { case idle, checking, upToDate, available(AppRelease), failed(String) }
	@Published private(set) var state: State = .idle
	@Published private(set) var latestRelease: AppRelease?
	var isChecking: Bool { state == .checking }

	func check(using service: AppUpdateServiceProtocol, currentVersion: String) async {
		guard !isChecking else { return }
		latestRelease = nil; state = .checking
		do {
			let release = try await service.latestRelease(); try Task.checkCancellation()
			let installed = currentVersion.trimmingCharacters(in: .whitespacesAndNewlines)
			let isBeta = installed.hasSuffix("-beta")
			let numVer = isBeta ? String(installed.dropLast("-beta".count)) : installed
			guard let current = AppReleaseVersion(numVer), let latest = AppReleaseVersion(release.version) else { throw AppUpdateError.invalidVersion }
			latestRelease = release; state = (latest > current || (isBeta && latest == current)) ? .available(release) : .upToDate
		} catch is CancellationError { state = .idle }
		catch { state = Task.isCancelled ? .idle : .failed(error.localizedDescription) }
	}
}
