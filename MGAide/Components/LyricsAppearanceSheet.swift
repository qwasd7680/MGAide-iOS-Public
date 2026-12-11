import SwiftUI

struct LyricsAppearance: DynamicProperty {
	static let scaleRange = (2.0 / 3.0)...2.0
	@AppStorage("mgaide.lyricsScale") private var rawScale = 1.0
	@AppStorage("mgaide.lyricsWeight") private var rawWeight = 800

	static func clampScale(_ value: Double) -> Double { value.isFinite ? min(max(value, scaleRange.lowerBound), scaleRange.upperBound) : 1.0 }
	static func sanitizeWeight(_ value: Int) -> Int { ((min(max(value, 100), 900) + 50) / 100) * 100 }
	var scale: Double { get { Self.clampScale(rawScale) } nonmutating set { rawScale = Self.clampScale(newValue) } }
	var weight: Int { get { Self.sanitizeWeight(rawWeight) } nonmutating set { rawWeight = Self.sanitizeWeight(newValue) } }
	var scaleBinding: Binding<Double> { Binding(get: { scale }, set: { scale = $0 }) }
	var weightBinding: Binding<Int> { Binding(get: { weight }, set: { weight = $0 }) }
	var fontWeight: Font.Weight {
		switch weight {
		case 100: .ultraLight; case 200: .thin; case 300: .light; case 400: .regular
		case 500: .medium; case 600: .semibold; case 700: .bold; case 900: .black; default: .heavy
		}
	}
}

struct LyricsAppearanceSheet: View {
	let previewLine: String
	@Environment(\.dismiss) private var dismiss
	@ScaledMetric(relativeTo: .title) private var previewSize: CGFloat = 28
	private var appearance = LyricsAppearance()

	var body: some View {
		let trimmed = previewLine.trimmingCharacters(in: .whitespacesAndNewlines)
		NavigationStack {
			Form {
				Section {
					(trimmed.isEmpty ? Text("示例歌词预览") : Text(verbatim: trimmed))
						.font(.system(size: previewSize * appearance.scale, weight: appearance.fontWeight))
						.frame(maxWidth: .infinity, minHeight: 82, alignment: .leading).padding(.vertical, 8)
				}
				Section {
					VStack(alignment: .leading, spacing: 8) {
						LabeledContent("歌词字号") { Text(appearance.scale, format: .percent.precision(.fractionLength(0))).monospacedDigit() }
						Slider(value: appearance.scaleBinding, in: LyricsAppearance.scaleRange)
							.accessibilityLabel("歌词字号").accessibilityValue(Text(appearance.scale, format: .percent.precision(.fractionLength(0))))
					}
					Picker("歌词字重", selection: appearance.weightBinding) { ForEach(1...9, id: \.self) { Text(($0 * 100).formatted()).tag($0 * 100) } }
					Button("恢复默认") { appearance.scale = 1; appearance.weight = 800 }
				}
			}
			.navigationTitle("歌词外观").navigationBarTitleDisplayMode(.inline)
			.toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
		}.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
	}
}
