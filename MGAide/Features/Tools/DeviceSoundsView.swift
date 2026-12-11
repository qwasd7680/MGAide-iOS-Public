import AppIntents
import SwiftUI
import UniformTypeIdentifiers

enum DeviceSoundEvent: String, AppEnum, CaseIterable, Identifiable {
    case charging, disconnected
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "充电事件"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.charging: "连接充电器", .disconnected: "断开充电器"]
    var id: Self { self }; var title: LocalizedStringKey { self == .charging ? "充电提示音" : "断电提示音" }
    var symbol: String { self == .charging ? "bolt.fill" : "bolt.slash.fill" }; var keyword: String { self == .charging ? "充电" : "断电" }
}

private struct DeviceSoundSelection: Codable, Sendable {
    let title: String, source: String, filename: String
    private static var folder: URL { URL.applicationSupportDirectory.appending(path: "Device Sounds", directoryHint: .isDirectory) }
    var localFile: URL { Self.folder.appending(path: filename) }
    private static func key(for event: DeviceSoundEvent) -> String { "mgaide.deviceSounds." + event.rawValue }
    static func cleanExtension(_ raw: String) -> String { let e = raw.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }; return (1...8).contains(e.count) ? e : "mp3" }
    static func cleanFilename(_ raw: String) -> String { let s = raw.components(separatedBy: CharacterSet(charactersIn: "/\\?%*|\"<>:\n\r")).joined().trimmingCharacters(in: .whitespacesAndNewlines); return s.isEmpty ? "sound" : s }
    static func current(for event: DeviceSoundEvent) -> Self? {
        guard let data = UserDefaults.standard.data(forKey: key(for: event)), let saved = try? JSONDecoder().decode(Self.self, from: data), FileManager.default.fileExists(atPath: saved.localFile.path) else { return nil }; return saved
    }
    static func save(_ item: MaterialItem, for event: DeviceSoundEvent, cachedFile: URL?) async throws {
        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default; var tempFile: URL?; defer { if let tempFile { try? fm.removeItem(at: tempFile) } }
            let source: URL
            if let cachedFile { source = cachedFile } else {
                guard let url = URL(string: item.url), ["https", "http"].contains(url.scheme?.lowercased() ?? "") else { throw URLError(.badURL) }
                let (temp, response) = try await URLSession.shared.download(from: url); tempFile = temp
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }; source = temp
            }
            try Task.checkCancellation()
            let saved = Self(title: item.title, source: item.url, filename: UUID().uuidString + "." + cleanExtension(item.fileExtension)), data = try JSONEncoder().encode(saved)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true); try fm.copyItem(at: source, to: saved.localFile)
            let previous = current(for: event); UserDefaults.standard.set(data, forKey: key(for: event)); if let previous { try? fm.removeItem(at: previous.localFile) }
        }.value
    }
}

private enum DeviceSoundError: Error, CustomLocalizedStringResourceConvertible {
    case missingSelection; var localizedStringResource: LocalizedStringResource { "请先在毛怪助手的「工具 → 响铃音效」中选择该事件的音效。" }
}

struct SelectedDeviceSoundIntent: AppIntent {
    static let title: LocalizedStringResource = "获取充电事件音效"
    static let description = IntentDescription("获取在毛怪助手中选定的音频，可作为快捷指令「播放声音」的输入。")
    @Parameter(title: "充电事件") var event: DeviceSoundEvent
    static var parameterSummary: some ParameterSummary { Summary("获取\(\.$event)的音效") }
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        guard let saved = DeviceSoundSelection.current(for: event) else { throw DeviceSoundError.missingSelection }
        let ext = DeviceSoundSelection.cleanExtension(saved.localFile.pathExtension)
        return .result(value: IntentFile(data: try Data(contentsOf: saved.localFile), filename: "\(DeviceSoundSelection.cleanFilename(saved.title)).\(ext)", type: UTType(filenameExtension: ext) ?? .audio))
    }
}

struct DeviceSoundsView: View {
    @State private var editing: DeviceSoundEvent?; @State private var selectionTitles: [DeviceSoundEvent: String] = [:]
    var body: some View {
        List {
            Section("事件音效") {
                ForEach(DeviceSoundEvent.allCases) { event in
                    NavRowButton(action: { editing = event }) {
                        LabeledContent { if let title = selectionTitles[event] { Text(verbatim: title).foregroundStyle(.secondary) } else { Text("选择音效").foregroundStyle(.secondary) } } label: { Label(event.title, systemImage: event.symbol) }
                    }
                }
            }
            Section("快捷指令自动化") {
                Text("在「快捷指令」的「自动化」中新建「充电器」自动化，选择连接或断开。添加「获取充电事件音效」并选取同一事件，再添加「播放声音」。").font(.callout)
                Link(destination: URL(string: "shortcuts://")!) { Label("打开快捷指令", systemImage: "arrow.up.forward.app") }
            }
        }.navigationTitle("响铃音效").navigationBarTitleDisplayMode(.inline).onAppear(perform: refresh).sheet(item: $editing, onDismiss: refresh) { DeviceSoundPicker(event: $0) }
    }
    private func refresh() { selectionTitles = DeviceSoundEvent.allCases.reduce(into: [:]) { $0[$1] = DeviceSoundSelection.current(for: $1)?.title } }
}

private struct NavRowButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button(action: action) {
            HStack {
                label()
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }.tint(.primary)
    }
}

private struct DeviceSoundPicker: View {
    let event: DeviceSoundEvent; @ObservedObject private var materials = MaterialService.shared; @Environment(\.dismiss) private var dismiss
    @State private var chosen: String?; @State private var options: [MaterialItem] = []; @State private var featured: [MaterialItem] = []
    @State private var remaining: [MaterialItem] = []; @State private var loading = true; @State private var saving = false; @State private var saveFailed = false; @State private var search = ""
    init(event: DeviceSoundEvent) { self.event = event; _chosen = State(initialValue: DeviceSoundSelection.current(for: event)?.source) }
    var body: some View {
        NavigationStack {
            Group {
                if loading || materials.isLoading { ProgressView("正在加载音效…") }
                else if options.isEmpty { ContentUnavailableView { Label("暂无可用音效", systemImage: "waveform.slash") } actions: { Button("重试") { Task { await load() } } } }
                else if featured.isEmpty && remaining.isEmpty { ContentUnavailableView.search(text: search) }
                else { List { if !featured.isEmpty { Section(event.title) { rows(featured) } }; if !remaining.isEmpty { Section("其他音效") { rows(remaining) } } } }
            }
            .disabled(saving).searchable(text: $search, prompt: "搜索音效").navigationTitle(event.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { if saving { ProgressView("正在保存音效…").labelStyle(.iconOnly) } else { Button("保存") { saving = true }.disabled(!options.contains { $0.url == chosen }) } }
            }
            .task { await load() }.task(id: saving) { if saving { await save() } }
            .onChange(of: materials.items) { _, _ in rebuildOptions() }.onChange(of: search) { _, _ in rebuildSections() }.onDisappear { materials.stopPreview() }
            .alert("音效保存失败", isPresented: $saveFailed) { Button("好") {} } message: { Text("请检查网络和可用存储空间，然后重试。") }
        }
    }
    private func rows(_ list: [MaterialItem]) -> some View {
        ForEach(list, id: \.url) { sound in
            Button { chosen = sound.url; materials.togglePreview(sound) } label: {
                HStack(spacing: 12) {
                    Image(systemName: materials.previewingURL == sound.url ? "stop.circle.fill" : "play.circle").foregroundStyle(Color.accentColor).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) { Text(verbatim: sound.title).foregroundStyle(.primary); if let tips = sound.tips, !tips.isEmpty { Text(verbatim: tips).font(.caption).foregroundStyle(.secondary) } }
                    Spacer(); if chosen == sound.url { Image(systemName: "checkmark").accessibilityHidden(true) }
                }
            }.accessibilityHint("选择并试听").accessibilityAddTraits(chosen == sound.url ? .isSelected : [])
        }
    }
    private func rebuildOptions() {
        var seen = Set<String>()
        options = materials.items.filter { guard let u = URL(string: $0.url), ["http", "https"].contains(u.scheme?.lowercased() ?? ""), u.host != nil else { return false }; return seen.insert($0.url).inserted }; rebuildSections()
    }
    private func rebuildSections() {
        var rec: [MaterialItem] = [], other: [MaterialItem] = [], rest: [MaterialItem] = []
        for item in options {
            let tips = item.tips ?? ""; guard search.isEmpty || item.title.localizedStandardContains(search) || tips.localizedStandardContains(search) else { continue }
            if tips.contains(event.keyword) { if item.title.contains("推荐") { rec.append(item) } else { other.append(item) } } else { rest.append(item) }
        }
        featured = rec + other; remaining = rest
    }
    private func load() async { loading = true; await materials.load(); rebuildOptions(); loading = false }
    private func save() async {
        defer { saving = false }; guard let item = options.first(where: { $0.url == chosen }) else { return }; materials.stopPreview()
        do { try await DeviceSoundSelection.save(item, for: event, cachedFile: materials.localURL(for: item)); dismiss() } catch { if !Task.isCancelled { saveFailed = true } }
    }
}
