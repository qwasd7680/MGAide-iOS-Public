import SwiftUI

struct MemorialDayView: View {
	@EnvironmentObject private var appModel: AppModel
	@Environment(\.scenePhase) private var scenePhase
	@StateObject private var viewModel = MemorialDayViewModel()
	@State private var selectedEntry: MemorialDayEntry?

	var body: some View {
		AsyncResourceContainer(
			isLoading: viewModel.isLoading, isEmpty: viewModel.entries.isEmpty,
			errorMessage: viewModel.errorMessage, loadingTitle: "正在加载纪念日…", errorTitle: "加载失败",
			onRetry: reload
		) {
			if viewModel.occurrences.isEmpty {
				ContentUnavailableView("暂无纪念日", systemImage: "calendar", description: Text("点击刷新或稍后再来看看。"))
					.overlay(alignment: .bottom) { Button("刷新", action: reload).padding(.bottom, 40) }
			} else {
				ScrollView {
					VStack(alignment: .leading, spacing: 16) {
						HStack {
							Label("最近的纪念日", systemImage: "calendar.badge.clock").font(.headline)
							Spacer()
							Text("共 \(viewModel.occurrences.count) 个").font(.caption).foregroundStyle(.secondary)
						}
						if let error = viewModel.errorMessage {
							HStack(alignment: .top, spacing: 12) {
								Text(error).font(.footnote).foregroundStyle(.secondary)
								Spacer(minLength: 0)
								Button("重试", action: reload).font(.footnote.weight(.semibold))
							}
						}
						LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 12)], spacing: 12) {
							ForEach(viewModel.occurrences) { occ in
								Button { selectedEntry = occ.entry } label: { card(for: occ) }.buttonStyle(.plain)
							}
						}
					}.padding(20).readableContent()
				}.refreshable { await viewModel.load(using: appModel.memorialDayService) }
			}
		}
		.themedPageBackground().navigationTitle("纪念日").navigationBarTitleDisplayMode(.inline)
		.onAppear { Task { await viewModel.loadIfNeeded(using: appModel.memorialDayService) } }
		.onChange(of: scenePhase) { _, phase in if phase == .active { viewModel.refreshDates() } }
		.onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in viewModel.refreshDates() }
		.sheet(item: $selectedEntry) { detailSheet(for: $0) }
	}

	private func reload() { Task { await viewModel.load(using: appModel.memorialDayService) } }

	private func card(for occ: MemorialDayOccurrence) -> some View {
		let secondary: Color = occ.isToday ? .white.opacity(0.85) : .secondary
		let bg: Color = occ.isToday ? .accentColor : (occ.entry.isHanserBirthday ? .accentColor.opacity(0.13) : Color(.secondarySystemGroupedBackground))
		return VStack(alignment: .leading, spacing: 10) {
			HStack(alignment: .firstTextBaseline, spacing: 12) {
				Text(occ.entry.title).font(.headline).foregroundStyle(occ.isToday ? .white : .primary).frame(maxWidth: .infinity, alignment: .leading)
				Text(occ.nextDate, format: .dateTime.month(.defaultDigits).day())
					.font(.subheadline.weight(.semibold))
					.foregroundStyle(occ.isToday ? .white : (occ.daysUntilNext <= 30 ? Color.accentColor : .primary))
					.fixedSize(horizontal: true, vertical: false)
			}
			if !occ.entry.content.isEmpty { Text(occ.entry.content).font(.subheadline).foregroundStyle(secondary).lineLimit(2) }
			Text(occ.distanceLabel).font(.caption).foregroundStyle(secondary)
		}
		.frame(maxWidth: .infinity, alignment: .leading).padding(16)
		.background(bg, in: RoundedRectangle(cornerRadius: 20)).contentShape(RoundedRectangle(cornerRadius: 20))
		.accessibilityElement(children: .combine).accessibilityHint("查看纪念日详情")
	}

	private func detailSheet(for entry: MemorialDayEntry) -> some View {
		let occ = viewModel.occurrences.first { $0.entry.id == entry.id }
		let sections: [(String, String)] = [
			("日期", entry.dateLabel), entry.content.isEmpty ? nil : ("备注", entry.content),
			(occ?.totalDays ?? -1) >= 0 ? ("从最早一次纪念日至今", "已过去 \(occ!.totalDays)天") : nil
		].compactMap { $0 }
		return NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 22) {
					if let occ {
						VStack(alignment: .leading, spacing: 4) {
							Text(occ.isToday ? "今天就是纪念日" : "距离下次纪念日").font(.subheadline).foregroundStyle(.secondary)
							Text(occ.countdownLabel).font(.largeTitle.bold()).foregroundStyle(Color.accentColor)
							Text(occ.nextDate, format: .dateTime.year().month().day()).font(.subheadline).foregroundStyle(.secondary)
						}
					}
					ForEach(sections, id: \.0) { title, value in
						VStack(alignment: .leading, spacing: 6) {
							Text(title).font(.subheadline).foregroundStyle(.secondary)
							Text(value).font(.body).textSelection(.enabled)
						}
					}
				}.frame(maxWidth: .infinity, alignment: .leading).padding(24).readableContent()
			}
			.themedPageBackground().navigationTitle(entry.title).navigationBarTitleDisplayMode(.inline)
			.toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { selectedEntry = nil } } }
		}.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
	}
}
