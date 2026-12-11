import SwiftUI
import UIKit

struct HandheldDanmakuView: View {
    @AppStorage("mgaide.danmaku.message") private var message = "Hanser"; @AppStorage("mgaide.danmaku.recent") private var recentData = Data()
    @State private var style = DanmakuStyle.saved(); @State private var display: DanmakuMessage?; @State private var showStyle = false; @FocusState private var editing: Bool
    private let presets = ["Hanser", "憨憨放心飞\n毛怪永相随", "憨憨奶瓶所指\n毛怪心之所向", "小天使", "好听", "好听好听", "憨色儿", "好快的cece"]
    var body: some View {
        let recent = (try? JSONDecoder().decode([String].self, from: recentData)) ?? [], trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        List {
            Section { DanmakuBoard(message: .text(message), style: style, paused: showStyle || display != nil).frame(height: 132).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
            Section("自定义弹幕") {
                TextField("输入应援文字", text: $message, axis: .vertical).lineLimit(1...5).focused($editing)
                Button { guard !trimmed.isEmpty else { return }; recentData = (try? JSONEncoder().encode(Array(([trimmed] + recent.filter { $0 != trimmed }).prefix(3)))) ?? recentData; present(.text(trimmed)) } label: { Label("全屏展示", systemImage: "arrow.up.left.and.arrow.down.right") }.disabled(trimmed.isEmpty)
            }
            if !recent.isEmpty { Section("最近使用") { ForEach(recent, id: \.self) { text in Button { message = text; present(.text(text)) } label: { Text(verbatim: text) } } } }
            Section("预置弹幕") {
                ForEach(presets, id: \.self) { text in Button { present(.text(text)) } label: { Text(verbatim: text) } }
                Button { present(.image) } label: { Label("憨憨放心飞，出事自己背", systemImage: "photo") }
            }.tint(.primary)
        }
        .navigationTitle("手持弹幕").navigationBarTitleDisplayMode(.inline).scrollDismissesKeyboard(.interactively)
        .toolbar { ToolbarItem(placement: .primaryAction) { Button("弹幕设置", systemImage: "slider.horizontal.3") { showStyle = true } } }
        .sheet(isPresented: $showStyle) { DanmakuStyleSheet(message: message, style: $style) }
        .fullScreenCover(item: $display) { DanmakuPresentation(message: $0, style: style) }.onChange(of: style) { _, new in new.save() }
    }
    private func present(_ item: DanmakuMessage) { editing = false; display = item }
}

private enum DanmakuMessage: Hashable, Identifiable { case text(String), image; var id: Self { self } }

private struct DanmakuStyle: Codable, Equatable {
    var landscape = true, scrolling = false, bold = true, blink = false, shake = 0.0, speed = 1.0, scale = 1.0, ink = 0xFFFFFF, paper = 0x000000
    private static let key = "mgaide.danmaku.style"
    var clamped: Self {
        func c(_ v: Double, _ r: ClosedRange<Double>, _ d: Double) -> Double { v.isFinite ? min(max(v, r.lowerBound), r.upperBound) : d }
        var copy = self; copy.speed = c(speed, 0.2...5, 1); copy.scale = c(scale, 0.6...1.4, 1); copy.shake = c(shake, 0...1, 0); return copy
    }
    static func saved() -> Self { (UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()).clamped }
    func save() { if let data = try? JSONEncoder().encode(clamped) { UserDefaults.standard.set(data, forKey: Self.key) } }
    static func color(_ rgb: Int) -> Color { Color(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255) }
}

private struct DanmakuStyleSheet: View {
    let message: String; @Binding var style: DanmakuStyle; @Environment(\.dismiss) private var dismiss; @Environment(\.self) private var environment
    var body: some View {
        NavigationStack {
            Form {
                Section { DanmakuBoard(message: .text(message.isEmpty ? "Hanser" : message), style: style).frame(height: 100).clipShape(RoundedRectangle(cornerRadius: 16)).listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
                Section("显示") {
                    Picker("显示方向", selection: $style.landscape) { Text("横屏").tag(true); Text("竖屏").tag(false) }
                    Toggle("滚动弹幕", isOn: $style.scrolling); if style.scrolling { slider("滚动速度", $style.speed, 0.2...5) }
                    slider("文字大小", $style.scale, 0.6...1.4); Toggle("加粗字体", isOn: $style.bold)
                }
                Section("颜色与效果") {
                    ColorPicker("文字颜色", selection: color(\.ink), supportsOpacity: false); ColorPicker("背景颜色", selection: color(\.paper), supportsOpacity: false)
                    Toggle("文字闪烁", isOn: $style.blink); slider("文字抖动", $style.shake, 0...1)
                }
                Button("恢复默认样式") { style = DanmakuStyle() }
            }.navigationTitle("弹幕设置").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
    private func slider(_ title: LocalizedStringKey, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading) { LabeledContent(title) { Text(value.wrappedValue, format: .percent).monospacedDigit() }; Slider(value: value, in: range, step: 0.05) { Text(title) } }
    }
    private func color(_ key: WritableKeyPath<DanmakuStyle, Int>) -> Binding<Color> {
        Binding(get: { DanmakuStyle.color(style[keyPath: key]) }, set: { color in
            let r = color.resolve(in: environment), c = [r.red, r.green, r.blue].map { Int((max(0, min(1, $0)) * 255).rounded()) }; style[keyPath: key] = c[0] << 16 | c[1] << 8 | c[2]
        })
    }
}

private struct DanmakuBoard: View {
    let message: DanmakuMessage, style: DanmakuStyle; var paused = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion; @Environment(\.scenePhase) private var scenePhase; @State private var start = Date()
    var body: some View {
        let safe = style.clamped
        ZStack {
            DanmakuStyle.color(safe.paper)
            switch message {
            case .image: Image("DanmakuPreset").resizable().scaledToFit().padding(20).accessibilityLabel("憨憨放心飞，出事自己背")
            case let .text(text):
                let animated = !reduceMotion && (safe.scrolling || safe.blink || safe.shake > 0), singleLine = safe.scrolling ? text.split(whereSeparator: \.isWhitespace).joined(separator: " ") : text
                GeometryReader { geo in
                    let size = min(geo.size.width, geo.size.height) * 0.44 * safe.scale
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: paused || !animated || scenePhase != .active)) { timeline in
                        let elapsed = timeline.date.timeIntervalSince(start)
                        Group {
                            if safe.scrolling && !reduceMotion { marquee(singleLine, style: safe, fontSize: size, elapsed: elapsed) }
                            else { Text(verbatim: text).font(.system(size: max(1, size), weight: safe.bold ? .black : .regular)).minimumScaleFactor(0.04).multilineTextAlignment(.center).padding(12).frame(maxWidth: .infinity, maxHeight: .infinity) }
                        }.foregroundStyle(DanmakuStyle.color(safe.ink)).opacity(safe.blink && !reduceMotion ? 0.65 + 0.35 * cos(elapsed * 5) : 1).offset(y: reduceMotion ? 0 : sin(elapsed * 9) * safe.shake * size * 0.10)
                    }
                }.accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: text))
            }
        }.clipped()
    }
    private func marquee(_ line: String, style: DanmakuStyle, fontSize: CGFloat, elapsed: TimeInterval) -> some View {
        Canvas { context, bounds in
            guard fontSize > 0, fontSize.isFinite, bounds.width > 0, bounds.height > 0 else { return }
            let rendered = context.resolve(Text(verbatim: line).font(.system(size: fontSize, weight: style.bold ? .black : .regular)).foregroundStyle(DanmakuStyle.color(style.ink)))
            let stride = rendered.measure(in: CGSize(width: .infinity, height: bounds.height)).width + max(bounds.width * 0.25, 32); guard stride >= 1, stride.isFinite else { return }
            var x = -(max(0, elapsed) * fontSize * 1.6 * style.speed).truncatingRemainder(dividingBy: stride); guard x.isFinite else { return }
            while x < bounds.width { context.draw(rendered, at: CGPoint(x: x, y: bounds.height / 2), anchor: .leading); x += stride }
        }
    }
}

private struct DanmakuPresentation: View {
    let message: DanmakuMessage, style: DanmakuStyle
    @Environment(\.dismiss) private var dismiss; @Environment(\.scenePhase) private var scenePhase; @State private var priorIdleSetting: Bool?
    var body: some View {
        GeometryReader { geo in
            let rotate = (geo.size.width > geo.size.height) != (message != .image && style.landscape)
            DanmakuBoard(message: message, style: style).frame(width: rotate ? geo.size.height : geo.size.width, height: rotate ? geo.size.width : geo.size.height)
                .rotationEffect(rotate ? .degrees(90) : .zero).position(x: geo.size.width / 2, y: geo.size.height / 2)
        }.background(DanmakuStyle.color(style.paper).ignoresSafeArea())
         .overlay(alignment: .topTrailing) { Button { dismiss() } label: { Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44).background(.regularMaterial, in: Circle()) }.tint(.primary).accessibilityLabel("关闭").padding(8) }
         .statusBarHidden().accessibilityAction(.escape) { dismiss() }
         .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { if priorIdleSetting == nil { priorIdleSetting = UIApplication.shared.isIdleTimerDisabled }; UIApplication.shared.isIdleTimerDisabled = true } else { restoreIdleTimer() }
         }.onDisappear { restoreIdleTimer() }
    }
    private func restoreIdleTimer() { guard let prior = priorIdleSetting else { return }; UIApplication.shared.isIdleTimerDisabled = prior; priorIdleSetting = nil }
}
