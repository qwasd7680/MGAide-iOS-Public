import SwiftUI
import SwiftData
import SDWebImageSwiftUI

struct RadarView: View {
	@StateObject private var viewModel = RadarViewModel()
	@Environment(\.modelContext) private var modelContext
	@State private var showCaptureHistory = false

	private var readyCount: Int { viewModel.channelStates.values.filter { $0 == .ready }.count }
	private var statusTitle: String {
		guard viewModel.isScanning else { return "尚未开始发现" }
		if readyCount > 0 { return "发现中 · \(readyCount) 个通道已就绪" }
		return viewModel.channelStates.values.contains(.starting) ? "正在启动发现通道" : "发现通道暂不可用，请检查权限和网络"
	}

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 24) {
				VStack(alignment: .leading, spacing: 22) {
					HStack(alignment: .top, spacing: 16) {
						Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 30, weight: .medium)).foregroundStyle(Color.accentColor)
							.frame(width: 64, height: 64).background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 20))
						VStack(alignment: .leading, spacing: 6) {
							Text("发现身边的同好").font(.title2.bold())
							Text("双方打开雷达，通过蓝牙或本地网络发现彼此。").font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
						}
					}
					HStack(alignment: .firstTextBaseline, spacing: 8) {
						Text("\(viewModel.discoveredUsers.count)").font(.system(size: 48, weight: .semibold, design: .rounded)).monospacedDigit()
						Text("位用户已发现").font(.subheadline).foregroundStyle(.secondary); Spacer()
					}
					VStack(alignment: .leading, spacing: 12) {
						Label(statusTitle, systemImage: readyCount > 0 ? "antenna.radiowaves.left.and.right" : "info.circle")
							.font(.subheadline).foregroundStyle(readyCount > 0 ? Color.accentColor : Color.secondary)
						Button { viewModel.isScanning ? viewModel.stopScanning() : viewModel.startScanning() } label: {
							Label(viewModel.isScanning ? "停止发现" : "开始发现", systemImage: viewModel.isScanning ? "stop.fill" : "magnifyingglass")
								.font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
						}.buttonStyle(.borderedProminent).disabled(!viewModel.profileReady)
						if !viewModel.profileReady { Text("请先在「我的」登录账号，再开始发现。").font(.footnote).foregroundStyle(.secondary) }
					}
				}.padding(22).background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 26))

				VStack(alignment: .leading, spacing: 14) {
					Text("发现方式").font(.headline)
					let items: [(RadarChannel, String, String)] = [(.ble, "蓝牙", "antenna.radiowaves.left.and.right"), (.nsd, "本地网络浏览", "network"), (.udp, "局域网消息", "wifi")]
					VStack(spacing: 0) {
						ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
							if idx > 0 { Divider().padding(.leading, 44) }
							HStack(spacing: 12) {
								Image(systemName: item.2).foregroundStyle(Color.accentColor).frame(width: 24)
								Text(item.1).font(.subheadline); Spacer(minLength: 12)
								Text(viewModel.channelStates[item.0]?.title ?? "未启动").font(.caption)
									.foregroundStyle(viewModel.channelStates[item.0] == .ready ? Color.accentColor : Color.secondary).multilineTextAlignment(.trailing)
							}.padding(.vertical, 16)
						}
					}.padding(.horizontal, 16).background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
				}

				VStack(alignment: .leading, spacing: 14) {
					HStack {
						Text("发现的用户").font(.headline); Spacer()
						if !viewModel.discoveredUsers.isEmpty { Text("实时更新").font(.caption).foregroundStyle(.secondary) }
					}
					if viewModel.discoveredUsers.isEmpty {
						VStack(spacing: 12) {
							Image(systemName: "person.2.wave.2").font(.system(size: 32)).foregroundStyle(.tertiary)
							Text(viewModel.isScanning ? "暂未发现其他用户" : "准备好，开始一次相遇").font(.subheadline.weight(.medium))
							Text(viewModel.isScanning ? "请让对方也打开雷达，并开启蓝牙或连接同一局域网。" : "开始后，发现的用户会显示在这里。")
								.font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
						}.frame(maxWidth: .infinity).padding(28).background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
					} else {
						LazyVStack(spacing: 12) {
							ForEach(viewModel.discoveredUsers) { user in
								RadarUserCard(user: user, onChat: { viewModel.selectedUser = user; viewModel.feedback = nil; viewModel.showChat = true }, onCapture: { viewModel.captureUser(user, in: modelContext) })
							}
						}
					}
				}
			}.padding(20).frame(maxWidth: 720).frame(maxWidth: .infinity)
		}
		.themedPageBackground().navigationTitle("雷达").navigationBarTitleDisplayMode(.inline)
		.toolbar { ToolbarItem(placement: .topBarTrailing) { Button { showCaptureHistory = true } label: { Label("发现记录", systemImage: "clock.arrow.circlepath") } } }
		.sheet(isPresented: $showCaptureHistory) { RadarCaptureHistoryView() }
		.sheet(isPresented: $viewModel.showChat) { if let user = viewModel.selectedUser { RadarChatView(viewModel: viewModel, peer: user) } }
		.alert("雷达", isPresented: Binding(get: { viewModel.feedback != nil && !viewModel.showChat }, set: { if !$0 { viewModel.feedback = nil } })) { Button("好") { viewModel.feedback = nil } } message: { Text(viewModel.feedback ?? "") }
		.onAppear {
			if let e = try? modelContext.fetch(FetchDescriptor<UserInfoEntity>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])).first {
				viewModel.myUid = String(e.uid); viewModel.myName = e.nickname; viewModel.profileReady = true
			} else { viewModel.profileReady = false }
		}
		.onDisappear { if !viewModel.showChat { viewModel.stopScanning() } }
	}
}

struct RadarUserCard: View {
	let user: RadarUser
	let onChat, onCapture: () -> Void
	private var canChat: Bool { !(user.hostAddress ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

	var body: some View {
		VStack(alignment: .leading, spacing: 16) {
			HStack(spacing: 12) {
				WebImage(url: URL(string: user.avatarUrl)) { $0.resizable().scaledToFill() } placeholder: {
					Image(systemName: "person.fill").resizable().scaledToFit().padding(14).foregroundStyle(Color.accentColor).background(Color.accentColor.opacity(0.1))
				}.frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 16))
				VStack(alignment: .leading, spacing: 4) {
					Text(user.name.isEmpty ? "未命名用户" : user.name).font(.headline)
					Text("UID \(user.deviceId)").font(.caption).foregroundStyle(.secondary)
				}
				Spacer(minLength: 0)
			}
			VStack(alignment: .leading, spacing: 6) {
				Label(user.technologies.contains(.ble) ? "通过蓝牙发现" : "通过本地网络发现", systemImage: "antenna.radiowaves.left.and.right")
				if user.technologies.contains(.ble), user.rssi < 0, user.rssi >= -127 { Text("蓝牙信号 \(user.rssi) dBm · 距离与方位未知") }
				Text("最近发现：") + Text(user.lastSeenAt, style: .time)
			}.font(.caption).foregroundStyle(.secondary)
			Divider()
			HStack(spacing: 12) {
				Button(action: onCapture) { Label("保存记录", systemImage: "bookmark") }.buttonStyle(.bordered); Spacer(minLength: 0)
				Button(action: onChat) { Label("聊天", systemImage: "bubble.left") }.buttonStyle(.borderedProminent).disabled(!canChat)
			}
			if !canChat { Text("获取对方的局域网地址后可聊天。").font(.caption).foregroundStyle(.secondary) }
		}.padding(18).background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
	}
}

struct RadarCaptureHistoryView: View {
	@Query(sort: \RadarCaptureRecordEntity.capturedAt, order: .reverse) private var records: [RadarCaptureRecordEntity]
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		NavigationStack {
			List {
				if records.isEmpty { ContentUnavailableView("暂无发现记录", systemImage: "camera.viewfinder", description: Text("在雷达页面保存用户后，记录会显示在这里")) }
				ForEach(records, id: \.captureKey) { r in
					HStack(spacing: 12) {
						Image(systemName: "person.crop.circle.badge.checkmark").font(.system(size: 24)).foregroundStyle(Color.accentColor)
						VStack(alignment: .leading, spacing: 4) {
							Text(r.name).font(.system(size: 15, weight: .medium))
							Text(r.uid).font(.system(size: 12)).foregroundStyle(.secondary)
							Text(r.capturedAt, style: .relative).font(.system(size: 11)).foregroundStyle(.tertiary)
						}
						Spacer(); if let g = r.greeting, !g.isEmpty { Text("\"\(g)\"").font(.system(size: 12)).foregroundStyle(.orange).lineLimit(2) }
					}.padding(.vertical, 4)
				}
			}.navigationTitle("发现记录").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .topBarTrailing) { Button("关闭") { dismiss() } } }
		}
	}
}
