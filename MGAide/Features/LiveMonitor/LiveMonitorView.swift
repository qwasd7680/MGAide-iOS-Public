import SwiftUI

struct LiveMonitorView: View {
	@EnvironmentObject private var appModel: AppModel
	@StateObject private var model = LiveMonitorViewModel()
	@FocusState private var isUIDFocused: Bool

	var body: some View {
		Form {
			Section {
				Toggle("启用直播间小组件", isOn: Binding(
					get: { model.state.configuration.isEnabled }, set: { enabled in Task { await model.setEnabled(enabled) } }
				)).disabled(model.isBusy)
				HStack {
					Text("B 站 UID")
					TextField("11073", text: $model.uidText)
						.keyboardType(.numberPad).multilineTextAlignment(.trailing)
						.textInputAutocapitalization(.never).autocorrectionDisabled()
						.focused($isUIDFocused).accessibilityLabel("B 站用户 UID").disabled(model.isBusy)
				}
				Button("保存 UID") { isUIDFocused = false; Task { await model.saveUID() } }.disabled(model.isBusy || !model.hasUIDChanges)
			} header: { Text("监测对象") }
			  footer: { Text("填写用户主页的 UID，而非直播间号码。默认关注 Hanser（11073）。关闭后，小组件停止请求新的状态。") }
			Section("直播状态") {
				TimelineView(.periodic(from: .now, by: 60)) { statusView(at: $0.date) }
				if let snapshot = model.state.visibleSnapshot {
					Link(destination: snapshot.roomURL) { Label("打开直播间", systemImage: "arrow.up.right.square") }
				}
				Button { isUIDFocused = false; Task { await model.refresh() } } label: {
					HStack { Label("立即更新", systemImage: "arrow.clockwise"); Spacer(); if model.isBusy { ProgressView() } }
				}
				.disabled(model.isBusy || !model.state.configuration.isEnabled)
				if let message = model.operationError { Text(message).font(.footnote).foregroundStyle(.red) }
			}
			Section("添加到主屏幕") {
				Label("长按主屏幕空白处，选择「编辑」或「＋」添加小组件。", systemImage: "1.circle")
				Label("搜索「MGAide」，选择「B站直播间」的小号或中号样式。", systemImage: "2.circle")
				Label("点击小组件可打开直播间；未开启监测时可进入此页配置。", systemImage: "3.circle")
			}
			.font(.subheadline)
			Section {
				Text("小组件由 iOS 安排刷新，可能延迟，不能用于实时开播提醒。页面和小组件会显示上次获取时间；超过 1 小时标为状态可能已变化。可在此手动更新。")
					.font(.footnote).foregroundStyle(.secondary)
			}
		}
		.themedPageBackground().navigationTitle("直播间小组件").navigationBarTitleDisplayMode(.inline)
		.task { await model.load(using: appModel.liveMonitorService) }
		.toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("完成") { isUIDFocused = false } } }
	}

	private func statusView(at date: Date) -> some View {
		let symbol = model.state.configuration.isEnabled ? (model.state.visibleSnapshot?.status.systemImage ?? "clock") : "pause.circle"
		return VStack(alignment: .leading, spacing: 8) {
			Label(LocalizedStringKey(model.state.headline(at: date)), systemImage: symbol).font(.headline)
			if let snapshot = model.state.visibleSnapshot {
				if let title = snapshot.title { Text(title).font(.subheadline).lineLimit(3) }
				Text("上次获取：\(snapshot.fetchedAt.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
				if snapshot.isStale(at: date) { Text("状态可能已变化，请更新后查看。").font(.caption).foregroundStyle(.orange) }
			}
			if let message = model.state.errorMessage { Text(message).font(.footnote).foregroundStyle(.orange) }
		}
		.padding(.vertical, 4)
	}
}
