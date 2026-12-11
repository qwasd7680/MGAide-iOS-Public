import SwiftUI
import SwiftData
import SDWebImageSwiftUI
import CoreMotion

struct ExchangeHistoryView: View {
	@Environment(\.modelContext) private var modelContext; @Environment(\.dismiss) private var dismiss
	@Query(sort: \ExchangedCardEntity.exchangeDate, order: .reverse) private var cards: [ExchangedCardEntity]
	@State private var searchText = ""; @State private var selectedCard: ExchangedCardSnapshot?
	private static let groupDateFormatter: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy年MM月dd日"; return f }()
	private struct CardGroup: Identifiable { let id, date, city: String; let cards: [ExchangedCardSnapshot] }

	private var filteredCards: [ExchangedCardSnapshot] {
		let snapshots = cards.filter { !$0.isDeleted && $0.modelContext != nil }.map(ExchangedCardSnapshot.init)
		guard !searchText.isEmpty else { return snapshots }; let q = searchText.lowercased()
		return snapshots.filter { [$0.name, $0.cardId, $0.exchangeCity, $0.residence].contains { $0.lowercased().contains(q) } }
	}
	private var groupedCards: [CardGroup] {
		Dictionary(grouping: filteredCards) { "\(Self.groupDateFormatter.string(from: $0.exchangeDate))|\($0.exchangeCity.trimmingCharacters(in: .whitespacesAndNewlines))" }.map { key, list in
			let parts = key.split(separator: "|", maxSplits: 1)
			return CardGroup(id: key, date: String(parts[0]), city: parts.count > 1 ? String(parts[1]) : "", cards: list.sorted { $0.exchangeDate > $1.exchangeDate })
		}.sorted { ($0.cards.first?.exchangeDate ?? .distantPast) > ($1.cards.first?.exchangeDate ?? .distantPast) }
	}
	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 16) {
					Text("交换记录").font(.largeTitle.bold()).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.top, 8)
					if cards.isEmpty { ContentUnavailableView("暂无名片", systemImage: "person.crop.rectangle.stack", description: Text("交换的名片会收藏在这里")).padding(.top, 48) }
					else if filteredCards.isEmpty { ContentUnavailableView.search(text: searchText).padding(.top, 48) }
					else { LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) { ForEach(groupedCards, content: groupView) }.padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24) }
				}
			}.themedPageBackground().navigationTitle("交换记录").navigationBarTitleDisplayMode(.inline).searchable(text: $searchText, prompt: "搜索名称、UID、城市")
			.toolbar {
				ToolbarItem(placement: .cancellationAction) { Button("关闭", systemImage: "xmark") { dismiss() } }
				if !cards.isEmpty { ToolbarItem(placement: .primaryAction) { Menu { Button("清空记录", systemImage: "trash", role: .destructive, action: clearAll) } label: { Label("更多", systemImage: "ellipsis") } } }
			}.sheet(item: $selectedCard) { ExchangedCardDetailSheet(card: $0) }
		}
	}
	private func groupView(_ group: CardGroup) -> some View {
		VStack(alignment: .leading, spacing: 14) {
			VStack(alignment: .leading, spacing: 4) { Text(group.date).font(.headline.weight(.bold)); if !group.city.isEmpty { Text(group.city).font(.caption).foregroundStyle(.secondary) } }.frame(maxWidth: .infinity, alignment: .leading)
			LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 10) {
				ForEach(group.cards) { card in Button { selectedCard = card } label: { ExchangeCardView(card: card) }.buttonStyle(.plain).accessibilityLabel("\(card.name)，UID \(card.cardId)").accessibilityHint("查看名片详情") }
			}
		}.padding(16).background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24))
	}
	private func clearAll() { selectedCard = nil; Array(cards).forEach { modelContext.delete($0) }; do { try modelContext.save() } catch { print("[ExchangeHistory] clear all failed: \(error)") } }
}

struct ExchangeCardView: View {
	let card: ExchangedCardSnapshot
	static func colorsFor(_ card: ExchangedCardSnapshot) -> [Color] { CardStylePalette.colors(hexes: card.gradientColors, style: card.cardStyle) }
	var body: some View {
		GeometryReader { geometry in
			let scale = geometry.size.width / 340
			ZStack(alignment: .topLeading) {
				LinearGradient(colors: Self.colorsFor(card), startPoint: .bottomLeading, endPoint: .topTrailing)
				LinearGradient(colors: [.clear, .black.opacity(0.16)], startPoint: .top, endPoint: .bottom)
				VStack(alignment: .leading, spacing: 0) {
					HStack(alignment: .top) {
						ZStack {
							Circle().fill(.white.opacity(0.2)); Image(systemName: "person.fill").resizable().scaledToFit().padding(8).foregroundStyle(.white.opacity(0.9))
							if !card.avatar.isEmpty, let url = URL(string: card.avatar) { WebImage(url: url).resizable().scaledToFill() }
						}.frame(width: 64 * scale, height: 64 * scale).clipShape(Circle()).overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: max(1, 2 * scale)))
						Spacer(minLength: 8)
						VStack(alignment: .trailing, spacing: 5 * scale) {
							Text("MG Aide | 个人名信片").font(.system(size: max(7, 11 * scale), weight: .medium))
							Text("UID \(card.cardId)").font(.system(size: max(7, 10 * scale), design: .monospaced))
						}.foregroundStyle(.white.opacity(0.85)).lineLimit(1).minimumScaleFactor(0.7)
					}
					Spacer(minLength: 4)
					Text(card.name).font(.system(size: max(14, 30 * scale), weight: .bold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.65).shadow(color: .black.opacity(0.12), radius: 2, y: 1)
				}.padding(20 * scale)
			}.clipShape(RoundedRectangle(cornerRadius: max(10, 16 * scale))).overlay(RoundedRectangle(cornerRadius: max(10, 16 * scale)).strokeBorder(.white.opacity(0.18)))
		}.aspectRatio(1.7, contentMode: .fit)
	}
}

struct ExchangedCardDetailSheet: View {
	let card: ExchangedCardSnapshot; @Environment(\.dismiss) private var dismiss; @State private var showContent = false
	private static let detailDateFormatter: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy年M月d日 HH:mm"; return f }()
	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(spacing: 20) {
					InteractiveBusinessCard(colors: ExchangeCardView.colorsFor(card), name: card.name, message: card.message, residence: card.residence, tiltMultiplier: 18, revealDelay: 0.3, onReveal: { showContent = true }) { ExchangeCardView(card: card) }
						.aspectRatio(1.7, contentMode: .fit).padding(.horizontal, 20)
					Text("轻点名片，查看背面留言").font(.caption).foregroundStyle(.secondary)
					if showContent {
						VStack(alignment: .leading, spacing: 12) {
							if !card.signature.isEmpty { infoRow("quote.bubble.fill", "签名", card.signature) }
							if !card.residence.isEmpty { infoRow("mappin.circle.fill", "居住地", card.residence) }
							if !card.exchangeCity.isEmpty { infoRow("location.fill", "交换地点", card.exchangeCity) }
							infoRow("clock.fill", "交换时间", Self.detailDateFormatter.string(from: card.exchangeDate))
						}.padding(16).background(Color(.secondarySystemGroupedBackground)).clipShape(RoundedRectangle(cornerRadius: 12)).padding(.horizontal, 16).transition(.opacity.combined(with: .move(edge: .bottom)))
					}
				}.padding(.vertical, 16).readableContent(maxWidth: 600)
			}.themedPageBackground().navigationTitle(card.name).navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
		}
	}
	private func infoRow(_ icon: String, _ label: LocalizedStringKey, _ value: String) -> some View {
		HStack(spacing: 10) { Image(systemName: icon).font(.system(size: 14)).foregroundColor(.accentColor).frame(width: 20); Text(label).font(.caption).foregroundColor(.secondary).frame(width: 50, alignment: .leading); Text(value).font(.subheadline) }
	}
}

@MainActor class MotionManager: ObservableObject {
	@Published var roll = 0.0; @Published var pitch = 0.0; private let manager = CMMotionManager()
	init() {
		manager.deviceMotionUpdateInterval = 1.0 / 30.0; guard manager.isDeviceMotionAvailable else { return }
		manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
			guard let motion else { return }; let r = motion.attitude.roll / 1.05, p = motion.attitude.pitch / 1.05
			Task { @MainActor [weak self] in self?.roll = r.isFinite ? max(-1, min(1, r)) : 0; self?.pitch = p.isFinite ? max(-1, min(1, p)) : 0 }
		}
	}
	deinit { manager.stopDeviceMotionUpdates() }
}
extension Color {
	init(hex: String) {
		let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted); var v: UInt64 = 0; Scanner(string: clean).scanHexInt64(&v); let ok = clean.count == 6
		self.init(red: ok ? Double((v >> 16) & 0xFF) / 255 : 0.5, green: ok ? Double((v >> 8) & 0xFF) / 255 : 0.5, blue: ok ? Double(v & 0xFF) / 255 : 0.5)
	}
}
