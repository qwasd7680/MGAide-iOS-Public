import SwiftUI
import WidgetKit

var musicWidgetLanguage: AppLanguage { .widgetPreference(in: LiveMonitorConstants.appGroupIdentifier) }

@main
struct MGAideLiveWidgetBundle: WidgetBundle {
    var body: some Widget {
        MGAideLiveWidget()
        MGAideMusicPlayerWidget()
        MGAideMusicLyricsWidget()
        MGAideMusicShortcutsWidget()
    }
}

struct MGAideLiveWidget: Widget {
    let kind = LiveMonitorConstants.widgetKind
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: LiveMonitorTimelineProvider()) { entry in
            LiveMonitorWidgetView(entry: entry)
                .environment(\.locale, musicWidgetLanguage.locale)
                .containerBackground(for: .widget) {
                    LinearGradient(colors: [Color(red: 0.19, green: 0.13, blue: 0.27), Color(red: 0.10, green: 0.12, blue: 0.21)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
        }
        .configurationDisplayName("B站直播间")
        .description("查看关注的直播间状态。系统定期刷新，非实时开播提醒；在毛怪助手中配置 UID。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct LiveMonitorEntry: TimelineEntry {
    let date: Date
    let state: LiveMonitorState
    static var preview: LiveMonitorEntry {
        let now = Date()
        return LiveMonitorEntry(date: now, state: LiveMonitorState(
            configuration: LiveMonitorConfiguration(isEnabled: true),
            snapshot: LiveRoomSnapshot(uid: 11073, roomID: 48743, status: .live, title: "今天也一起听歌吧", fetchedAt: now)
        ))
    }
}

struct LiveMonitorTimelineProvider: TimelineProvider {
    private let service = LiveMonitorService()
    func placeholder(in context: Context) -> LiveMonitorEntry { .preview }

    func getSnapshot(in context: Context, completion: @escaping (LiveMonitorEntry) -> Void) {
        if context.isPreview { completion(.preview); return }
        Task { completion(LiveMonitorEntry(date: Date(), state: await service.loadState())) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LiveMonitorEntry>) -> Void) {
        Task {
            let state = await service.refresh(force: false)
            let now = Date()
            var entries = [LiveMonitorEntry(date: now, state: state)]
            if state.configuration.isEnabled, let snapshot = state.visibleSnapshot {
                let staleAt = snapshot.fetchedAt.addingTimeInterval(LiveMonitorConstants.staleInterval)
                if staleAt > now { entries.append(LiveMonitorEntry(date: staleAt, state: state)) }
            }
            let policy: TimelineReloadPolicy = state.configuration.isEnabled
                ? .after(now.addingTimeInterval(LiveMonitorConstants.refreshInterval)) : .never
            completion(Timeline(entries: entries, policy: policy))
        }
    }
}

private struct LiveMonitorWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: LiveMonitorEntry
    private var state: LiveMonitorState { entry.state }
    private var snapshot: LiveRoomSnapshot? { state.visibleSnapshot }
    private var isEnabled: Bool { state.configuration.isEnabled }
    private var accent: Color {
        guard isEnabled, state.errorMessage == nil, snapshot?.isStale(at: entry.date) != true else { return .orange }
        switch snapshot?.status {
        case .live: return Color(red: 1, green: 0.49, blue: 0.65)
        case .replay: return .cyan
        default: return Color(white: 0.75)
        }
    }

    var body: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 9) {
                Label("B站直播间", systemImage: "play.tv.fill").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.7))
                Label(LocalizedStringKey(state.headline(at: entry.date)), systemImage: statusIcon)
                    .font(.system(size: family == .systemSmall ? 20 : 23, weight: .bold))
                    .foregroundStyle(accent).minimumScaleFactor(0.75).lineLimit(1)
                Text(state.configuration.uid == 11073 ? "Hanser · 11073" : "UID \(state.configuration.uid)")
                    .font(.caption).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                Spacer(minLength: 0)
                freshness
            }
            if family == .systemMedium {
                VStack(alignment: .leading, spacing: 8) {
                    (isEnabled ? snapshot.flatMap(\.title).map { Text(verbatim: $0) } ?? Text("关注每一次开播") : Text("把直播间放到桌面"))
                        .font(.subheadline.weight(.medium)).foregroundStyle(.white).lineLimit(3)
                    Text(LocalizedStringKey(isEnabled && snapshot != nil ? "点击打开直播间 ↗" : "点击前往设置 ↗")).font(.caption).foregroundStyle(accent)
                    Spacer(minLength: 0)
                    Text("系统定期刷新 · 非实时").font(.system(size: 10)).foregroundStyle(.white.opacity(0.6))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .widgetURL(state.widgetURL)
    }

    private var statusIcon: String {
        guard isEnabled else { return "pause.circle.fill" }
        return snapshot?.status.systemImage ?? (state.errorMessage == nil ? "clock" : "exclamationmark.triangle")
    }

    @ViewBuilder private var freshness: some View {
        VStack(alignment: .leading, spacing: 3) {
            if !isEnabled {
                Text(LocalizedStringKey(state.errorMessage == nil ? "点击配置监测" : "打开 App 检查配置"))
            } else {
                if state.errorMessage != nil {
                    Text(LocalizedStringKey(snapshot == nil ? "请稍后重试" : "更新失败 · 保留上次状态")).foregroundStyle(.orange)
                } else if snapshot?.isStale(at: entry.date) == true {
                    Text("状态可能已变化").foregroundStyle(.orange)
                }
                if let snapshot {
                    HStack(spacing: 3) { Text("更新于"); Text(snapshot.fetchedAt, style: .time) }
                        .accessibilityLabel("上次获取：\(snapshot.fetchedAt.formatted(date: .abbreviated, time: .shortened))")
                } else {
                    Text("等待系统刷新")
                }
            }
        }
        .font(.system(size: 10)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
    }
}
