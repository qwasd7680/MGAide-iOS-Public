import SwiftUI
import SwiftData
import EFQRCode
import AlertKit

struct CardChangeView: View {
	@StateObject private var viewModel = CardChangeViewModel(); @Environment(\.modelContext) private var modelContext
	@Query(sort: \UserInfoEntity.updatedAt, order: .reverse) private var cachedUsers: [UserInfoEntity]
	@Query(sort: \BusinessCardProfileEntity.updatedAt, order: .reverse) private var profileDetails: [BusinessCardProfileEntity]
	@State private var showCamera = false; @State private var qrImage: UIImage?; @State private var receivedCard: IdentityCard?; @State private var showBLE = false
	private let timer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

	var body: some View {
		GeometryReader { geo in
			let isWide = geo.size.width > 700
			ZStack {
				Color("DefaultThemeBackground").ignoresSafeArea()
				VStack(spacing: isWide ? 20 : 16) {
					Picker("方式", selection: $showBLE) { Text("扫码交换").tag(false); Text("蓝牙交换").tag(true) }.pickerStyle(.segmented).padding(.horizontal, isWide ? 48 : 16)
					if showBLE { bleExchangeView } else { qrExchangeView }
				}.readableContent(maxWidth: 640)
				if let card = receivedCard {
					Color.black.opacity(0.4).ignoresSafeArea().onTapGesture { receivedCard = nil }
					ReceivedCardOverlay(card: card, onSave: { saveCard(card); receivedCard = nil }, onDismiss: { receivedCard = nil }).padding(.horizontal, 24).readableContent(maxWidth: 560)
				}
			}
		}.onAppear { regenerateQR(); Task { _ = try? await APIClient.shared.getAndPersistUserInfo(in: modelContext); regenerateQR() } }
		.onReceive(timer) { _ in regenerateQR() }
		.onChange(of: viewModel.peerCard) { _, newCard in if let card = newCard { receivedCard = card; viewModel.peerCard = nil } }
		.onDisappear { viewModel.stopAll() }.navigationTitle("名片交换").navigationBarTitleDisplayMode(.inline)
	}
	private var qrExchangeView: some View {
		VStack {
			Spacer()
			if showCamera { ScannerView { code in processScannedCode(code); showCamera = false }.frame(width: 300, height: 300).clipShape(RoundedRectangle(cornerRadius: 16)) }
			else if let qrImage { Image(uiImage: qrImage).resizable().interpolation(.none).scaledToFit().frame(width: 280, height: 280).padding(12).background(Color.white).clipShape(RoundedRectangle(cornerRadius: 16)).shadow(radius: 4) }
			else { ProgressView() }
			Spacer()
			actionButton(showCamera ? "显示我的二维码" : "扫描对方二维码", icon: showCamera ? "qrcode" : "camera.fill", tint: .accentColor) { showCamera.toggle() }
		}
	}
	private var bleExchangeView: some View {
		let active = viewModel.isAdvertising || viewModel.isExchanging
		return VStack(spacing: 16) {
			Spacer()
			VStack(spacing: 8) {
				Image(systemName: viewModel.isAdvertising ? "antenna.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash").font(.system(size: 48)).foregroundColor(viewModel.isAdvertising ? .accentColor : .secondary)
				if viewModel.isExchanging { Text("正在交换...").font(.subheadline).foregroundColor(.secondary) }
				else if let device = viewModel.discoveredDeviceName { Text("发现: \(device)").font(.subheadline).foregroundColor(.accentColor) }
				else { Text(viewModel.isAdvertising ? "正在搜索附近设备..." : "点击下方按钮开始搜索").font(.subheadline).foregroundColor(.secondary) }
				if let error = viewModel.errorMessage { Text(error).font(.caption).foregroundColor(.red) }
			}
			Spacer()
			actionButton(active ? "停止搜索" : "开始搜索附近设备", icon: active ? "stop.circle.fill" : "play.circle.fill", tint: active ? .red : .accentColor) {
				if active { viewModel.stopAll() } else { viewModel.startTwoWayExchange(myCard: buildIdentityCard()) }
			}
		}
	}
	private func actionButton(_ title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
		Button(action: action) { Label(title, systemImage: icon).font(.subheadline.weight(.medium)).frame(maxWidth: .infinity).padding(.vertical, 14).background(tint).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12)) }.padding(.horizontal, 16).padding(.bottom, 20)
	}
	private func regenerateQR() {
		guard let u = cachedUsers.first else { return }
		let info = UserInfo(uid: u.uid, nickname: u.nickname, avatar: u.avatar, role: u.role, status: u.status, exp: u.exp, contribution: u.contribution, sign: u.sign, auth: u.auth, authentication: u.authentication, location: u.location, isp: u.isp, sex: u.sex, birthday: u.birthday)
		let d = profileDetails.first, style = CardStylePalette.current
		let payload = BusinessCardPayload.make(userInfo: info, cardStyle: CardStyle(backgroundGradient: style.backgroundGradient, cardStyle: style.cardStyle), profile: Profile(contact: d?.contact ?? "", message: d?.message ?? "", residence: d?.residence ?? "", contactType: d?.contactType ?? "未定义"), ts: Int64(Date().timeIntervalSince1970 * 1000))
		guard let data = try? JSONEncoder().encode(payload), let gen = try? EFQRCode.Generator("mgaide_card_v2:\(data.base64EncodedString())", style: .basic(params: EFStyleBasicParams())) else { return }
		qrImage = try? gen.toImage(width: 500)
	}
	private func processScannedCode(_ code: String) {
		let prefix = "mgaide_card_v2:", encoded = code.hasPrefix(prefix) ? String(code.dropFirst(prefix.count)) : ""
		guard !encoded.isEmpty, let data = Data(base64UrlEncoded: encoded) ?? Data(base64Encoded: encoded), let payload = try? JSONDecoder().decode(BusinessCardPayload.self, from: data) else {
			AlertKitAPI.present(title: "无效的名片二维码", icon: .error, style: .iOS17AppleMusic, haptic: .error); return
		}
		guard abs(Int64(Date().timeIntervalSince1970 * 1000) - payload.ts) <= 30_000 else {
			AlertKitAPI.present(title: "二维码已过期，请让对方重新生成", icon: .error, style: .iOS17AppleMusic, haptic: .error); return
		}
		let c = payload.card
		receivedCard = IdentityCard(id: c.id, name: c.name, avatar: c.avatar, signature: c.signature, exchangeDate: c.exchangeDate, cardStyle: c.cardStyle, backgroundGradient: c.backgroundGradient, backgroundImageUrl: nil, message: c.message, contact: c.contact, contactType: c.contactType, residence: c.residence, exchangeCity: nil, exchangeLatitude: nil, exchangeLongitude: nil, webCardId: nil)
	}
	private func buildIdentityCard() -> IdentityCard {
		let now = Int64(Date().timeIntervalSince1970 * 1000)
		guard let u = cachedUsers.first else { return IdentityCard(id: "", name: "", avatar: "", signature: "", exchangeDate: now, cardStyle: nil, backgroundGradient: nil, backgroundImageUrl: nil, message: nil, contact: nil, contactType: nil, residence: nil, exchangeCity: nil, exchangeLatitude: nil, exchangeLongitude: nil, webCardId: nil) }
		let p = profileDetails.first, style = CardStylePalette.current
		return IdentityCard(id: String(u.uid), name: u.nickname, avatar: u.avatar, signature: u.sign, exchangeDate: now, cardStyle: style.cardStyle, backgroundGradient: style.backgroundGradient, backgroundImageUrl: nil, message: p?.message, contact: p?.contact, contactType: p?.contactType, residence: p?.residence, exchangeCity: nil, exchangeLatitude: nil, exchangeLongitude: nil, webCardId: nil)
	}
	private func saveCard(_ card: IdentityCard) { modelContext.insert(ExchangedCardEntity(from: card)); try? modelContext.save(); AlertKitAPI.present(title: "已保存「\(card.name)」的名片", icon: .done, style: .iOS17AppleMusic, haptic: .success) }
}

struct InteractiveBusinessCard<Front: View>: View {
	let colors: [Color]; let name: String; let message, residence: String?
	var tiltMultiplier = 18.0, revealDelay = 0.1; var onReveal: (() -> Void)?
	@ViewBuilder let front: () -> Front
	@StateObject private var motion = MotionManager()
	@State private var spinDegrees = 0.0; @State private var isVisible = false; @State private var isFlipped = false
	var body: some View {
		let gx = motion.roll.isFinite ? 0.5 + CGFloat(motion.roll) * 0.3 : 0.5, gy = motion.pitch.isFinite ? 0.5 - CGFloat(motion.pitch) * 0.3 : 0.5
		ZStack {
			front().opacity(isFlipped ? 0 : 1).rotation3DEffect(.degrees(isFlipped ? 180 : 0), axis: (0, 1, 0))
			cardBack.opacity(isFlipped ? 1 : 0).rotation3DEffect(.degrees(isFlipped ? 0 : -180), axis: (0, 1, 0))
			GeometryReader { g in RadialGradient(colors: [.white.opacity(0.3), .white.opacity(0.1), .clear], center: UnitPoint(x: gx, y: gy), startRadius: 0, endRadius: g.size.width.isFinite ? max(1, g.size.width * 0.8) : 1).blendMode(.overlay) }.clipShape(RoundedRectangle(cornerRadius: 16))
		}.clipShape(RoundedRectangle(cornerRadius: 16)).shadow(color: .black.opacity(0.2), radius: 12, x: 0, y: 6)
		.rotation3DEffect(.degrees(spinDegrees), axis: (0, 1, 0)).rotation3DEffect(.degrees(motion.roll * tiltMultiplier), axis: (0, 1, 0)).rotation3DEffect(.degrees(motion.pitch * tiltMultiplier), axis: (1, 0, 0))
		.scaleEffect(isVisible ? 1 : 0.85).opacity(isVisible ? 1 : 0).animation(.easeOut(duration: 0.12), value: motion.roll)
		.onTapGesture { withAnimation(.easeInOut(duration: 0.35)) { isFlipped.toggle() } }
		.onAppear {
			withAnimation(.easeInOut(duration: 1.0)) { spinDegrees = 720 }
			DispatchQueue.main.asyncAfter(deadline: .now() + revealDelay) { withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { isVisible = true; onReveal?() } }
		}
	}
	private var cardBack: some View {
		let hasMsg = message?.isEmpty == false
		return LinearGradient(colors: colors, startPoint: .topTrailing, endPoint: .bottomLeading).overlay {
			VStack(spacing: 12) {
				Spacer(); Text("卡片留言").font(.caption.weight(.medium)).foregroundColor(.white.opacity(0.6))
				Text(hasMsg ? message! : "这只毛怪很懒，没有给你留言呢").font(hasMsg ? .body : .subheadline).foregroundColor(.white.opacity(hasMsg ? 1 : 0.5)).multilineTextAlignment(.center); Spacer()
				HStack { Spacer(); Text("—— \(residence?.isEmpty == false ? "\(residence!). " : "")\(name)").font(.caption).foregroundColor(.white.opacity(0.5)) }
			}.padding(20)
		}
	}
}

struct ReceivedCardOverlay: View {
	let card: IdentityCard; let onSave: () -> Void; let onDismiss: () -> Void
	private var colors: [Color] { CardStylePalette.colors(hexes: card.backgroundGradient, style: card.cardStyle) }
	var body: some View {
		VStack(spacing: 16) {
			Text("收到名片").font(.headline); Text("确认保存到交换记录？").font(.subheadline).foregroundColor(.secondary)
			InteractiveBusinessCard(colors: colors, name: card.name, message: card.message, residence: card.residence, tiltMultiplier: 15, revealDelay: 0.1) {
				LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing).overlay {
					VStack(alignment: .leading) {
						HStack {
							if !card.avatar.isEmpty, let url = URL(string: card.avatar) { AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Circle().fill(.white.opacity(0.3)) }.frame(width: 48, height: 48).clipShape(Circle()).overlay(Circle().stroke(.white, lineWidth: 2)) }
							VStack(alignment: .leading, spacing: 2) { Text(card.name).font(.title3.weight(.bold)).foregroundColor(.white); Text(card.signature).font(.caption).foregroundColor(.white.opacity(0.8)).lineLimit(1).marquee() }
							Spacer(); Text("MG Aide").font(.caption2.weight(.medium)).foregroundColor(.white.opacity(0.6))
						}; Spacer()
					}.padding(20)
				}
			}.frame(height: 190)
			HStack(spacing: 12) {
				Button("忽略", action: onDismiss).frame(maxWidth: .infinity).padding(.vertical, 12).background(Color(.systemGray5)).clipShape(RoundedRectangle(cornerRadius: 10))
				Button("确认交换", action: onSave).frame(maxWidth: .infinity).padding(.vertical, 12).background(Color.accentColor).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 10))
			}
		}.padding(20).background(Color("DeafultTheme")).clipShape(RoundedRectangle(cornerRadius: 20)).shadow(radius: 10)
	}
}

extension Data {
	init?(base64UrlEncoded string: String) {
		var b = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
		let rem = b.count % 4; if rem > 0 { b += String(repeating: "=", count: 4 - rem) }
		self.init(base64Encoded: b)
	}
}
