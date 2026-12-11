import Foundation
import Compression

struct DishResponse: Codable { let dishes: [DishItem] }
struct CategoriesResponse: Codable { let categories: [String] }
struct SnacksResponse: Codable { let snack_groups: [SnackItem] }
struct HanserPickItem: Codable, Identifiable { let title, link: String; var id: String { link } }
struct NavLink: Codable, Hashable { let amap, baidu: String }
struct PriceItem: Codable, Hashable { let name, price: String }

struct DishItem: Identifiable, Codable, Hashable {
	var id: UUID = UUID()
	let shopid, dish_name, kind, category, image, business_hours, address: String
	let star_rating: Int
	let images, phones, reviews: [String]
	let intro: String?
	let nav: [NavLink]
	let prices: [PriceItem]
	let nearbyShops: [String]?
	let shop_not_unique: Bool?

	enum ClosureStatus: String { case closed = "关闭", originalClosed = "原店已关" }
	private static let closureTagRegex = try? NSRegularExpression(pattern: #"[\[［【]\s*(关闭|原店已关)\s*[\]］】]"#)
	var closureStatus: ClosureStatus? {
		let r = NSRange(dish_name.startIndex..., in: dish_name)
		guard let m = Self.closureTagRegex?.firstMatch(in: dish_name, range: r),
			  let range = Range(m.range, in: dish_name) else { return nil }
		return dish_name[range].contains(ClosureStatus.originalClosed.rawValue) ? .originalClosed : .closed
	}
	var displayName: String { Self.displayName(for: dish_name) }
	static func displayName(for name: String) -> String {
		let r = NSRange(name.startIndex..., in: name)
		let clean = (closureTagRegex?.stringByReplacingMatches(in: name, range: r, withTemplate: "") ?? name)
			.trimmingCharacters(in: .whitespacesAndNewlines)
		return clean.isEmpty ? name : clean
	}

	enum CodingKeys: String, CodingKey {
		case shopid, dish_name, kind, category, star_rating, image, images, intro,
			 business_hours, address, phones, nav, prices, reviews, shop_not_unique
		case nearbyShops = "nearby_shops"
	}

	private enum LegacyKeys: String, CodingKey { case shop_name }

	init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		let legacy = try decoder.container(keyedBy: LegacyKeys.self)
		shopid = try c.decodeIfPresent(String.self, forKey: .shopid) ?? ""
		dish_name = try c.decodeIfPresent(String.self, forKey: .dish_name)
			?? legacy.decodeIfPresent(String.self, forKey: .shop_name) ?? ""
		kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? ""
		category = try c.decodeIfPresent(String.self, forKey: .category) ?? ""
		star_rating = try c.decodeIfPresent(Int.self, forKey: .star_rating) ?? 0
		image = try c.decodeIfPresent(String.self, forKey: .image) ?? ""
		images = try c.decodeIfPresent([String].self, forKey: .images) ?? []
		intro = try c.decodeIfPresent(String.self, forKey: .intro)
		business_hours = try c.decodeIfPresent(String.self, forKey: .business_hours) ?? ""
		address = try c.decodeIfPresent(String.self, forKey: .address) ?? ""
		phones = try c.decodeIfPresent([String].self, forKey: .phones) ?? []
		nav = try c.decodeIfPresent([NavLink].self, forKey: .nav) ?? []
		prices = try c.decodeIfPresent([PriceItem].self, forKey: .prices) ?? []
		reviews = try c.decodeIfPresent([String].self, forKey: .reviews) ?? []
		nearbyShops = try c.decodeIfPresent([String].self, forKey: .nearbyShops)
		shop_not_unique = try c.decodeIfPresent(Bool.self, forKey: .shop_not_unique)
	}
}

extension Array where Element == DishItem {
	func openStoresFirst() -> [DishItem] {
		var open: [DishItem] = [], closed: [DishItem] = [], placeholders: [DishItem] = []
		for d in self {
			if d.kind.isEmpty && d.image.isEmpty && d.images.isEmpty { placeholders.append(d) }
			else if d.closureStatus == .closed { closed.append(d) }
			else { open.append(d) }
		}
		return open + closed + placeholders
	}
}

struct SnackItem: Identifiable, Codable, Hashable {
	let id: String
	let name, imageUrl, posterUrl, intro: String?
	let reviews: [String]?
	let shops, mgShops: [DishItem]

	enum CodingKeys: String, CodingKey {
		case name = "snack_name", imageUrl = "image", posterUrl = "poster", intro, reviews, shops, mgShops = "mgshops"
	}

	init(from decoder: Decoder) throws {
		let c = try decoder.container(keyedBy: CodingKeys.self)
		id = UUID().uuidString
		name = try c.decodeIfPresent(String.self, forKey: .name)
		imageUrl = try c.decodeIfPresent(String.self, forKey: .imageUrl)
		posterUrl = try c.decodeIfPresent(String.self, forKey: .posterUrl)
		intro = try c.decodeIfPresent(String.self, forKey: .intro)
		reviews = try c.decodeIfPresent([String].self, forKey: .reviews)
		shops = try c.decodeIfPresent([DishItem].self, forKey: .shops) ?? []
		mgShops = try c.decodeIfPresent([DishItem].self, forKey: .mgShops) ?? []
	}

	func hash(into hasher: inout Hasher) { hasher.combine(id) }
	static func == (lhs: SnackItem, rhs: SnackItem) -> Bool { lhs.id == rhs.id }
}

// MARK: - Xiamen Guide / Sacred Site (ported from Android)

struct GuideSection: Identifiable {
	let name, content: String
	var id: String { name }
}

struct SacredSpot: Identifiable {
	let timestamp, author, imagePath, navUri: String
	var id: String { timestamp }
}

enum SacredSiteItem {
	case text(String, Int)
	case imageRow([String])
}

let gulangyuSections: [GuideSection] = [
	GuideSection(name: "📌 前言", content: "更新于 2025.8.2\n很多人顾虑鼓浪屿到底值不值得去，但其实四个字就能说清楚：来都来了。\n它适合爱逛景的人，这里不太适合吃，回厦门岛内会比较值。然后岛上也没有太多载具，基本靠腿，虽然也能坐坐观光车，一般还是做好全程徒步的准备吧。"),
	GuideSection(name: "🧳 出发前", content: "买船票、买零食和水(别太重了)、身份证\n鼓浪屿核心景点 小程序进行学生认证(如果你是学生)"),
	GuideSection(name: "🎫 船票选购", content: "提前一周买\n唯一购票小程序: 屿见厦门(微信/支付宝 都行)\n出发码头: 推荐 东渡客码头(原厦鼓码头)\n到达码头: 按自己行程选择\n怎么回去：看好码头写的时间段点即可，能过夜，早上下午晚上凌晨都有船。但也请规划好时间，每个时间段开发的码头不一样，18点后只能走 三丘田 回到 轮渡码头\n船票买35的就行，据了解80的体验过并没差别"),
	GuideSection(name: "🏛️ 景点", content: "不急着买票，随时可买\n学生半价\n购票小程序：鼓浪屿核心景点\n都可以去，日光岩的话比较建议第一批坐船然后速通，免得后续太多人\n景点尽早去，下午四点会陆续闭馆\n有些免费展馆需要提前一天预约，请在出发前做好充足准备"),
	GuideSection(name: "🚌 观光车", content: "价格\n三丘田码头环岛 50元\n三丘田 - 内厝澳 20元\n三丘田 - 鼓浪别墅 30元\n三丘田 - 菽庄花园 40元\n顺序\n三丘田 - 燕尾山公园 - 内厝澳 - 鼓浪别墅 - 菽庄花园 - 三丘田\n提示\n1.运营时间：9:00 - 18:00\n2.身高1.2以下免费、1.2-1.4半价、1.4以上全票\n3.车票当日有效"),
	GuideSection(name: "🍜 吃喝", content: "实在想在岛上吃的，可以往鼓浪屿内部走走，外围那圈比较贵，里面那些价格还算可以，作为景区来说"),
	GuideSection(name: "📸 《一道厦门》同款", content: "提醒你岛上能拍到憨同款照片，具体机位请在 毛怪助手－厦门－特供服务－圣地巡游 中查看"),
	GuideSection(name: "💡 其他建议", content: "1.不建议在鼓浪屿进行 除景点外 的 消费\n2.以前猫多，现在应该是少了，居民楼那边偶儿能看到\n3.我觉得不要在岛上的 六意 便利店买东西，岛上还有别的，罗森都比它便宜")
]

let sacredSpots: [SacredSpot] = [
	SacredSpot(timestamp: "1:40", author: "Photo by Hanser", imagePath: "2025/06/22/dsC8pMuy_1m40s_part.jpg", navUri: "amapuri://viewMap?lat=24.438722893413217&lon=118.06430295109746&poiname=%E7%A6%8F%E5%BB%BA%E7%9C%81%E5%8E%A6%E9%97%A8%E5%B8%82%E6%80%9D%E6%98%8E%E5%8C%BA%E9%BC%93%E5%A3%B0%E8%B7%AF5%E5%8F%B7&dev=0"),
	SacredSpot(timestamp: "2:10", author: "Photo by Hanser", imagePath: "2025/06/22/KWAmBboz_2m10s_part.jpg", navUri: "amapuri://route/plan?strategy=0&dev=0&dlat=24.43874731235599&dlon=118.0873994529247&dname=%E7%A6%8F%E5%BB%BA%E7%9C%81%E5%8E%A6%E9%97%A8%E5%B8%82%E6%80%9D%E6%98%8E%E5%8C%BA%E6%B2%99%E5%9D%A1%E5%B0%BE22%E5%8F%B7")
]

let sacredSiteOriginalPostURL = "https://2550505.com/post/266737"
let sacredSiteMapImagePath = "2025/07/23/DLBrZaGW_ydxmcm.webp"
let sacredSiteMapFolderURI = "amapuri://ajx_favorites/folder?data=%7B%22ugcId%22%3A%2206701934260186302001%22%2C%22forceCustom%22%3Atrue%2C%22pathId%22%3A6%7D&page_type=amap_common_landing&page_url=https://guinness.autonavi.com/activity/2020CommonLanding/index.html&container=default&share_type=image&share_from=favorites_FavoriteFolder&share_from_type=AJX&share_channelSpm=amap.28986168.call.call_amap&o_b_p=%7B%22call_log_id%22%3A%22call_native_page_default%22%7D&call_type=schema"
let sacredSiteRegionLuaGzipBase64 = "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"

// MARK: - Gzip + Lua parser (ported from Android)

func decodeGzipBase64(_ base64: String) -> String? {
	guard let data = Data(base64Encoded: base64), data.count > 18 else { return nil }
	let payload = data.subdata(in: 10..<(data.count - 8))
	let dstSize = payload.count * 8 + 1024 * 1024
	let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: dstSize)
	defer { dst.deallocate() }
	let n = payload.withUnsafeBytes { src -> Int in
		guard let base = src.baseAddress else { return 0 }
		return compression_decode_buffer(dst, dstSize, base.assumingMemoryBound(to: UInt8.self), payload.count, nil, COMPRESSION_ZLIB)
	}
	return n > 0 ? String(data: Data(bytes: dst, count: n), encoding: .utf8) : nil
}

func parseSacredSiteItems(from lua: String) -> [SacredSiteItem] {
	let lines = lua.components(separatedBy: "\n")
	let imagePathRx = try? NSRegularExpression(pattern: "src=\"(\\d{4}/\\d{2}/\\d{2}/[^\"]+)\"")
	let textRx = try? NSRegularExpression(pattern: "text=\"([^\"]*)\"")
	let sizeRx = try? NSRegularExpression(pattern: "textSize=\"(\\d+)sp\"")
	func matches(_ rx: NSRegularExpression?, in s: String) -> [String] {
		guard let rx else { return [] }
		let ns = s as NSString
		return rx.matches(in: s, range: NSRange(location: 0, length: ns.length)).compactMap {
			$0.numberOfRanges > 1 ? ns.substring(with: $0.range(at: 1)) : nil
		}
	}
	var result: [SacredSiteItem] = [], i = 0
	while i < lines.count {
		let line = lines[i]
		if line.contains("HorizontalScrollView") {
			var brace = 0, paths: [String] = [], j = i
			while j < lines.count {
				let seg = lines[j]
				brace += seg.filter { $0 == "{" }.count - seg.filter { $0 == "}" }.count
				paths.append(contentsOf: matches(imagePathRx, in: seg))
				if j > i && brace <= 0 { break }
				j += 1
			}
			var deduped: [String] = []
			for u in paths.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !u.isEmpty && deduped.last != u {
				deduped.append(u)
			}
			if !deduped.isEmpty { result.append(.imageRow(deduped)) }
			i = j + 1
			continue
		}
		let trimmed = line.trimmingCharacters(in: .whitespaces)
		if !trimmed.hasPrefix("--") && trimmed.contains("ImageView") {
			for k in i..<min(i + 30, lines.count) {
				if let u = matches(imagePathRx, in: lines[k]).first?.trimmingCharacters(in: .whitespacesAndNewlines), !u.isEmpty {
					result.append(.imageRow([u]))
					break
				}
				let t = lines[k].trimmingCharacters(in: .whitespaces)
				if k > i && (t == "}" || t == "}," || t.hasPrefix("},")) { break }
			}
		}
		if line.contains("TextView") {
			var text: String?, size: Int?
			for k in i..<min(i + 30, lines.count) {
				text = text ?? matches(textRx, in: lines[k]).first
				size = size ?? matches(sizeRx, in: lines[k]).first.flatMap(Int.init)
				if text != nil && size != nil { break }
			}
			let t = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
			if !t.isEmpty && t != "查看原帖" { result.append(.text(t, size ?? 15)) }
		}
		i += 1
	}
	return result
}
