import SwiftUI
import SwiftData

enum CardStylePalette {
	static let storageKey = "card_style_index"
	static let presets: [(name: String, hexes: [String])] = [
		("渐变橙", ["#FF6B00", "#FF9E00"]), ("渐变蓝", ["#1466BF", "#42A3F5"]), ("渐变绿", ["#00C754", "#FFD600"])
	]
	static func clampedIndex(_ index: Int) -> Int { min(max(index, 0), presets.count - 1) }
	static var savedIndex: Int { clampedIndex(UserDefaults.standard.integer(forKey: storageKey)) }
	static var current: (cardStyle: Int, backgroundGradient: [String]) { (savedIndex, presets[savedIndex].hexes) }
	static func colors(hexes: [String]? = nil, style: Int? = nil) -> [Color] {
		if let hexes, hexes.count >= 2 { return hexes.map(Color.init(hex:)) }
		return presets[((style ?? 0) % presets.count + presets.count) % presets.count].hexes.map(Color.init(hex:))
	}
}

struct CardStyleSheet: View {
	let profileDetails: [BusinessCardProfileEntity]
	let modelContext: ModelContext
	@Environment(\.dismiss) private var dismiss
	@State private var selectedStyle: Int

	init(profileDetails: [BusinessCardProfileEntity], modelContext: ModelContext) {
		self.profileDetails = profileDetails; self.modelContext = modelContext
		_selectedStyle = State(initialValue: CardStylePalette.savedIndex)
	}

	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(spacing: 20) {
					LinearGradient(colors: CardStylePalette.colors(style: CardStylePalette.clampedIndex(selectedStyle)), startPoint: .topLeading, endPoint: .bottomTrailing)
						.overlay(alignment: .leading) {
							VStack(alignment: .leading) {
								Text("MG Aide").font(.caption.weight(.medium)).foregroundColor(.white.opacity(0.7))
								Spacer()
								Text(profileDetails.first?.residence ?? "").font(.subheadline).foregroundColor(.white.opacity(0.9))
								Text(profileDetails.first?.message ?? "").font(.caption).foregroundColor(.white.opacity(0.7))
							}.padding(20)
						}.frame(height: 200).clipShape(RoundedRectangle(cornerRadius: 16)).padding(.horizontal, 16)
					LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
						ForEach(CardStylePalette.presets.indices, id: \.self) { i in
							Button { withAnimation(.snappy) { selectedStyle = i } } label: {
								VStack(spacing: 8) {
									LinearGradient(colors: CardStylePalette.colors(style: i), startPoint: .topLeading, endPoint: .bottomTrailing)
										.frame(height: 60).clipShape(RoundedRectangle(cornerRadius: 12))
									Text(CardStylePalette.presets[i].name).font(.caption).foregroundColor(.primary)
							}.padding(8)
								.background(RoundedRectangle(cornerRadius: 14).fill(selectedStyle == i ? Color.accentColor.opacity(0.15) : Color(.tertiarySystemGroupedBackground)))
								.overlay(RoundedRectangle(cornerRadius: 14).stroke(selectedStyle == i ? Color.accentColor : .clear, lineWidth: 2))
							}
						}
					}.padding(.horizontal, 16)
				}.padding(.vertical, 16)
			}
			.themedPageBackground().navigationTitle("卡面更替").navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
				ToolbarItem(placement: .confirmationAction) { Button("确定") { UserDefaults.standard.set(selectedStyle, forKey: CardStylePalette.storageKey); dismiss() } }
			}
		}
	}
}
