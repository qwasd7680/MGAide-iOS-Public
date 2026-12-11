import Foundation
import WidgetKit

@MainActor
final class LiveMonitorViewModel: ObservableObject {
    @Published private(set) var state = LiveMonitorState()
    @Published var uidText = "11073"
    @Published private(set) var isBusy = true
    @Published private(set) var operationError: String?
    private var service: LiveMonitorServiceProtocol?, hasLoaded = false
    var hasUIDChanges: Bool { uidText.trimmingCharacters(in: .whitespacesAndNewlines) != String(state.configuration.uid) }
    func load(using service: LiveMonitorServiceProtocol) async {
        self.service = service; guard !hasLoaded else { return }
        hasLoaded = true; state = await service.loadState(); uidText = String(state.configuration.uid); isBusy = false
        if state.configuration.isEnabled { await refresh(force: false) }
    }
    func saveUID() async { await configure(uid: uidText, isEnabled: state.configuration.isEnabled) }
    func setEnabled(_ isEnabled: Bool) async { await configure(uid: String(state.configuration.uid), isEnabled: isEnabled) }
    func refresh(force: Bool = true) async {
        guard state.configuration.isEnabled else { return }
        await runBusy { self.state = await $0.refresh(force: force); self.reloadWidget() }
    }
    private func configure(uid: String, isEnabled: Bool) async {
        await runBusy { s in
            self.state = try await s.updateConfiguration(uid: uid, isEnabled: isEnabled); self.uidText = String(self.state.configuration.uid); self.reloadWidget()
            if self.state.configuration.isEnabled { self.state = await s.refresh(force: true); self.reloadWidget() }
        }
    }
    private func runBusy(_ work: @MainActor (LiveMonitorServiceProtocol) async throws -> Void) async {
        guard let service, !isBusy else { return }; isBusy = true; operationError = nil; defer { isBusy = false }
        do { try await work(service) } catch { operationError = error.localizedDescription }
    }
    private func reloadWidget() { WidgetCenter.shared.reloadTimelines(ofKind: LiveMonitorConstants.widgetKind) }
}
