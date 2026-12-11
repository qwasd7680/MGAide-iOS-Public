import Foundation

@MainActor
final class MemorialDayViewModel: ObservableObject {
	@Published private(set) var entries: [MemorialDayEntry] = []
	@Published private(set) var occurrences: [MemorialDayOccurrence] = []
	@Published private(set) var isLoading = false
	@Published private(set) var errorMessage: String?
	private(set) var hasLoaded = false
	private let now: () -> Date, timeZone: () -> TimeZone
	init(now: @escaping () -> Date = Date.init, timeZone: @escaping () -> TimeZone = { .current }) { self.now = now; self.timeZone = timeZone }
	func loadIfNeeded(using service: MemorialDayServiceProtocol) async { refreshDates(); if !hasLoaded { await load(using: service) } }
	func load(using service: MemorialDayServiceProtocol) async {
		guard !isLoading else { return }
		isLoading = true; errorMessage = nil; defer { isLoading = false }
		do {
			let loaded = try await service.fetchMemorialDays(); try Task.checkCancellation()
			entries = loaded; hasLoaded = true; refreshDates()
		} catch is CancellationError {} catch let e as URLError where e.code == .cancelled {}
		catch { errorMessage = error.localizedDescription }
	}
	func refreshDates() { occurrences = MemorialDayCalculator(timeZone: timeZone()).sortedOccurrences(for: entries, on: now()) }
}
