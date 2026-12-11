import UIKit
import simd

struct RGBColor: Equatable {
	var r, g, b: Float

	init(r: Float, g: Float, b: Float) { self.r = r; self.g = g; self.b = b }

	init(_ uiColor: UIColor) {
		var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
		if uiColor.getRed(&r, green: &g, blue: &b, alpha: &a) { self.init(r: Float(r), g: Float(g), b: Float(b)) }
		else { self.init(r: 0.5, g: 0.5, b: 0.5) }
	}

	init(hsv: HSVColor) {
		let h = ((hsv.h.isFinite ? hsv.h : 0).truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1)
		let s = min(max(hsv.s.isFinite ? hsv.s : 0, 0), 1), v = min(max(hsv.v.isFinite ? hsv.v : 0, 0), 1)
		let sector = h * 6, idx = Int(sector) % 6, f = sector - Float(Int(sector))
		let p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f))
		switch idx {
		case 0: self.init(r: v, g: t, b: p)
		case 1: self.init(r: q, g: v, b: p)
		case 2: self.init(r: p, g: v, b: t)
		case 3: self.init(r: p, g: q, b: v)
		case 4: self.init(r: t, g: p, b: v)
		default: self.init(r: v, g: p, b: q)
		}
	}

	var hsv: HSVColor {
		let cr = r.isFinite ? min(max(r, 0), 1) : 0, cg = g.isFinite ? min(max(g, 0), 1) : 0, cb = b.isFinite ? min(max(b, 0), 1) : 0
		let mx = max(cr, cg, cb), mn = min(cr, cg, cb), d = mx - mn
		var h: Float = 0
		if d > 1e-6 {
			h = (mx == cr ? ((cg - cb) / d).truncatingRemainder(dividingBy: 6) : mx == cg ? (cb - cr) / d + 2 : (cr - cg) / d + 4) / 6
			if h < 0 { h += 1 }
		}
		return HSVColor(h: h, s: mx > 1e-6 ? d / mx : 0, v: mx)
	}

	var uiColor: UIColor { UIColor(red: CGFloat(min(max(r, 0), 1)), green: CGFloat(min(max(g, 0), 1)), blue: CGFloat(min(max(b, 0), 1)), alpha: 1) }

	func distanceSquared(to other: RGBColor) -> Float {
		let dr = r - other.r, dg = g - other.g, db = b - other.b
		return dr * dr + dg * dg + db * db
	}
}

struct HSVColor: Equatable { var h, s, v: Float }

/// 专辑封面取色服务：降采样 + 确定性 SIMD k-means 得到 4 个基色并按明暗主题压入固定明度区间。
enum AlbumPalette {
	private final class CachedPaletteBox { var light: [UIColor]??; var dark: [UIColor]?? }
	private struct SampledPixel { let rgb: SIMD3<Float>; let s, v: Float }

	private static let cacheLock = NSLock()
	private static let cache = NSMapTable<UIImage, CachedPaletteBox>.weakToStrongObjects()

	static func flowingColors(from image: UIImage, isDark: Bool) -> [UIColor]? {
		if let hit = cacheLock.withLock({ () -> [UIColor]?? in
			guard let box = cache.object(forKey: image) else { return nil }
			return isDark ? box.dark : box.light
		}) { return hit }

		let swatches = dominantSwatches(from: image, count: 4)
		let result: [UIColor]?
		if swatches.isEmpty { result = nil }
		else {
			var tuned = swatches.map { tunedColor($0, isDark: isDark) }
			while tuned.count < 4, let last = tuned.last { tuned.append(last) }
			result = tuned.map(\.uiColor)
		}

		cacheLock.withLock {
			let box = cache.object(forKey: image) ?? { let b = CachedPaletteBox(); cache.setObject(b, forKey: image); return b }()
			if isDark { box.dark = .some(result) } else { box.light = .some(result) }
		}
		return result
	}

	/// 一级调优：与安卓 `brighten` / `darken` 完全一致。
	static func tunedColor(_ color: RGBColor, isDark: Bool) -> RGBColor {
		var hsv = color.hsv
		hsv.s = min(max(hsv.s * 1.1, 0), 1)
		hsv.v = isDark ? min(max(0.30 + 0.15 * hsv.v, 0.30), 0.45) : min(max(0.84 + 0.20 * hsv.v, 0.84), 0.95)
		return RGBColor(hsv: hsv)
	}

	private static func dominantSwatches(from image: UIImage, count: Int) -> [RGBColor] {
		let pixels = sampledPixels(from: image, size: 40)
		guard !pixels.isEmpty else { return [] }
		var centers = seeds(from: pixels, count: count)
		let k = centers.count; guard k > 0 else { return [] }
		var sums = [SIMD3<Float>](repeating: .zero, count: k), counts = [Int](repeating: 0, count: k)

		for _ in 0..<8 {
			for i in 0..<k { sums[i] = .zero; counts[i] = 0 }
			for p in pixels {
				let rgb = p.rgb; var best = 0, bestD = simd_distance_squared(rgb, centers[0])
				for i in 1..<k {
					let d = simd_distance_squared(rgb, centers[i])
					if d < bestD { bestD = d; best = i }
				}
				sums[best] += rgb; counts[best] += 1
			}
			var maxShiftSq: Float = 0
			for i in 0..<k where counts[i] > 0 {
				let next = sums[i] / Float(counts[i])
				maxShiftSq = max(maxShiftSq, simd_distance_squared(next, centers[i]))
				centers[i] = next
			}
			if maxShiftSq < 1e-6 { break }
		}
		return centers.map { RGBColor(r: $0.x, g: $0.y, b: $0.z) }.sorted { $0.hsv.s > $1.hsv.s }
	}

	private static func seeds(from pixels: [SampledPixel], count: Int) -> [SIMD3<Float>] {
		var first = 0, bestS = pixels[0].s, bestV = pixels[0].v
		for i in 1..<pixels.count {
			let p = pixels[i]
			if p.s > bestS || (p.s == bestS && p.v > bestV) { bestS = p.s; bestV = p.v; first = i }
		}
		var result = [pixels[first].rgb]; result.reserveCapacity(count)
		var minDistSq = [Float](repeating: .greatestFiniteMagnitude, count: pixels.count)

		while result.count < count {
			let last = result[result.count - 1]; var bestIdx = -1, bestScore: Float = 0
			for i in 0..<pixels.count {
				let d = simd_distance_squared(pixels[i].rgb, last)
				if d < minDistSq[i] { minDistSq[i] = d }
				let score = minDistSq[i] * (0.25 + pixels[i].s)
				if score > bestScore { bestScore = score; bestIdx = i }
			}
			guard bestIdx >= 0 else { break }
			result.append(pixels[bestIdx].rgb)
		}
		return result
	}

	private static func sampledPixels(from image: UIImage, size: Int) -> [SampledPixel] {
		guard let cg = image.cgImage else { return [] }
		var bytes = [UInt8](repeating: 0, count: size * size * 4)
		guard let ctx = CGContext(data: &bytes, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
								  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
		ctx.interpolationQuality = .low
		ctx.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))

		var result: [SampledPixel] = []; result.reserveCapacity(size * size)
		for i in stride(from: 0, to: bytes.count, by: 4) {
			let a = bytes[i + 3]; guard a > 127 else { continue }
			let inv = 1.0 / Float(a)
			let r = min(1, Float(bytes[i]) * inv), g = min(1, Float(bytes[i + 1]) * inv), b = min(1, Float(bytes[i + 2]) * inv)
			let mx = max(r, max(g, b)); if mx < 0.08 { continue }
			let mn = min(r, min(g, b)), sat = mx > 1e-6 ? (mx - mn) / mx : 0
			if mx > 0.95 && sat < 0.08 { continue }
			result.append(SampledPixel(rgb: SIMD3(r, g, b), s: sat, v: mx))
		}
		return result
	}
}
