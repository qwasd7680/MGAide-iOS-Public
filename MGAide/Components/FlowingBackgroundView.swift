import MetalKit
import SwiftUI
import UIKit

/// 取色流光背景（播放界面），对齐安卓 `FlowingBackground`：大半径高斯色团 + 噪声域扭曲 + spring 轮转。
struct FlowingBackgroundView: View, Equatable {
	let colors: [Color]
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@Environment(\.scenePhase) private var scenePhase

	static func == (lhs: Self, rhs: Self) -> Bool { lhs.colors == rhs.colors }

	var body: some View {
		GeometryReader { geo in
			let config = FlowingBackgroundConfig.make(colors: colors, isDark: colorScheme == .dark, isTablet: geo.size.width >= 600)
			if !reduceMotion && FlowingBackgroundMetalView.isSupported {
				FlowingBackgroundMetalView(config: config, isPaused: scenePhase != .active)
			} else {
				LinearGradient(colors: config.baseColors, startPoint: .top, endPoint: .bottom)
			}
		}
	}
}

/// 流光参数（等价安卓 `BgEffectConfig.fromPalette` + 设备/主题预设）。
struct FlowingBackgroundConfig: Equatable {
	struct BlobColor: Equatable { var x, y, z, w: Float }

	private static func hex(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }
	static let defaultPalette = [hex(0xC9, 0x8B, 0xA6), hex(0x9E, 0x8A, 0xC9), hex(0x8F, 0xB8, 0xD9), hex(0xD9, 0xA0, 0x8C)]
	private static let fallbackDark = [hex(0x8C, 0x4A, 0x6B), hex(0x6B, 0x54, 0xA0), hex(0x4E, 0x7C, 0xA6), hex(0xA6, 0x71, 0x4E)]

	let baseColors: [Color]
	let gradientFloats: [Float]
	let blobs1, blobs2, blobs3: [BlobColor]
	let colorInterpPeriod, lightOffset, saturateOffset: Float

	static func make(colors: [Color], isDark: Bool, isTablet: Bool) -> FlowingBackgroundConfig {
		var source = Array(colors.prefix(4))
		if source.isEmpty { source = isDark ? fallbackDark : defaultPalette }
		while source.count < 4, let last = source.last { source.append(last) }
		let blobAlpha: Float = isDark ? 0.7 : 0.8, rgbs = source.map { RGBColor(UIColor($0)) }
		let tuned = rgbs.map { src -> BlobColor in
			var hsv = src.hsv
			hsv.s = isDark ? min(max(hsv.s * 1.35, 0.6), 1) : min(hsv.s * 1.15, 1)
			hsv.v = isDark ? min(max(0.32 + 0.38 * hsv.v, 0.32), 0.65) : min(max(0.84 + 0.22 * hsv.v, 0.84), 0.95)
			let rgb = RGBColor(hsv: hsv)
			return BlobColor(x: rgb.r, y: rgb.g, z: rgb.b, w: blobAlpha)
		}
		let shift: (Int) -> [BlobColor] = { off in (0..<tuned.count).map { tuned[($0 + off) % tuned.count] } }
		return FlowingBackgroundConfig(
			baseColors: source, gradientFloats: rgbs.flatMap { [$0.r, $0.g, $0.b, Float(1)] },
			blobs1: tuned, blobs2: shift(1), blobs3: shift(2),
			colorInterpPeriod: isTablet ? 7 : (isDark ? 8 : 5), lightOffset: isDark ? 0 : 0.1,
			saturateOffset: isTablet ? (isDark ? 0 : 0.2) : (isDark ? 0.17 : 0.2)
		)
	}

	func cycleColors(at stage: Float) -> [BlobColor] {
		(0..<4).map { i in let s = cycleBlobSIMD(at: stage, index: i); return BlobColor(x: s.x, y: s.y, z: s.z, w: s.w) }
	}

	/// Zero-allocation per-frame blob color interpolation.
	func cycleBlobSIMD(at stage: Float, index i: Int) -> SIMD4<Float> {
		let base = Int(stage.rounded(.down)), f = stage - Float(base)
		let b0 = ((base % 3) + 3) % 3, b1 = (b0 + 1) % 3
		let a = b0 == 0 ? blobs1[i] : (b0 == 1 ? blobs2[i] : blobs3[i])
		let b = b1 == 0 ? blobs1[i] : (b1 == 1 ? blobs2[i] : blobs3[i])
		return SIMD4(a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f, a.z + (b.z - a.z) * f, a.w + (b.w - a.w) * f)
	}
}

/// Low-frequency shader renders at <= 0.5 pt scale (<= 256px short side): 16x–36x fewer pixels with free hardware bilinear upscaling.
private final class ScaledMetalView: MTKView {
	override func layoutSubviews() {
		super.layoutSubviews()
		let target = FlowingBackgroundRenderer.targetDrawableSize(for: bounds.size)
		if drawableSize != target { drawableSize = target }
	}
}

private struct FlowingBackgroundMetalView: UIViewRepresentable {
	static let isSupported = MTLCreateSystemDefaultDevice() != nil
	let config: FlowingBackgroundConfig
	let isPaused: Bool
	final class Coordinator { let device = MTLCreateSystemDefaultDevice(), renderer = FlowingBackgroundRenderer(config: nil) }

	func makeCoordinator() -> Coordinator { Coordinator() }
	func makeUIView(context: Context) -> MTKView {
		let view = ScaledMetalView(frame: .zero, device: context.coordinator.device)
		view.preferredFramesPerSecond = 60; view.enableSetNeedsDisplay = false; view.autoResizeDrawable = false
		view.isOpaque = true; view.framebufferOnly = true; view.colorPixelFormat = .bgra8Unorm; view.isPaused = isPaused
		if let ml = view.layer as? CAMetalLayer { ml.isOpaque = true; ml.maximumDrawableCount = 3 }
		if let renderer = context.coordinator.renderer { renderer.update(config: config); view.delegate = renderer } else { view.isHidden = true }
		return view
	}
	func updateUIView(_ uiView: MTKView, context: Context) {
		context.coordinator.renderer?.update(config: config)
		if uiView.isPaused != isPaused { uiView.isPaused = isPaused }
	}
	static func dismantleUIView(_ uiView: MTKView, coordinator: Coordinator) {
		uiView.isPaused = true; uiView.delegate = nil; coordinator.renderer?.persistState()
	}
}

/// 全屏三角形 + 片段着色器，驱动时间/颜色 spring，跨重建续播，帧间隙 dt 钳制 0.1s。
final class FlowingBackgroundRenderer: NSObject, MTKViewDelegate {
	private static let stateLock = NSLock()
	private static var persistedTime: Float = 0, persistedStage: Float = 0
	private let commandQueue: MTLCommandQueue, pipelineState: MTLRenderPipelineState
	private var config: FlowingBackgroundConfig, time, stage, targetStage: Float
	private var velocity: Float = 0, nextStageTime: Float = .greatestFiniteMagnitude, lastDrawTime: CFTimeInterval?
	private var frameCounter: UInt32 = 0

	/// Caps drawable to <= 0.5x points and <= 256px short edge (e.g. 195x422 on iPhone 12 Pro vs 1170x2532 = 36x fewer pixels).
	static func targetDrawableSize(for bounds: CGSize) -> CGSize {
		guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0 else { return CGSize(width: 1, height: 1) }
		let shortSide = min(bounds.width, bounds.height)
		let scale = min(CGFloat(0.5), CGFloat(256) / max(shortSide, 1))
		return CGSize(width: max(1, (bounds.width * scale).rounded()), height: max(1, (bounds.height * scale).rounded()))
	}

	private static let sharedResources: (commandQueue: MTLCommandQueue, pipelineState: MTLRenderPipelineState)? = {
		guard let device = MTLCreateSystemDefaultDevice(),
			  let library = try? device.makeLibrary(source: shaderSource, options: nil),
			  let vf = library.makeFunction(name: "flowingVertex"), let ff = library.makeFunction(name: "flowingFragment"),
			  let queue = device.makeCommandQueue() else { return nil }
		let desc = MTLRenderPipelineDescriptor()
		desc.vertexFunction = vf; desc.fragmentFunction = ff; desc.colorAttachments[0].pixelFormat = .bgra8Unorm
		return (try? device.makeRenderPipelineState(descriptor: desc)).map { (queue, $0) }
	}()

	static func warmUp() { DispatchQueue.global(qos: .utility).async { _ = sharedResources } }
	static var isShaderAvailable: Bool { sharedResources != nil }

	init?(config: FlowingBackgroundConfig?) {
		guard let res = Self.sharedResources else { return nil }
		commandQueue = res.commandQueue; pipelineState = res.pipelineState
		self.config = config ?? FlowingBackgroundConfig.make(colors: [], isDark: false, isTablet: false)
		(time, stage) = Self.stateLock.withLock { (Self.persistedTime, Self.persistedStage) }
		targetStage = stage.rounded(.down) + 1
		super.init()
		nextStageTime = time + self.config.colorInterpPeriod * 0.5
	}

	deinit { persistState() }

	func persistState() { Self.stateLock.withLock { Self.persistedTime = time; Self.persistedStage = stage } }

	func update(config: FlowingBackgroundConfig) {
		guard config != self.config else { return }
		if abs(config.colorInterpPeriod - self.config.colorInterpPeriod) > 0.0001 {
			nextStageTime = min(nextStageTime, time + config.colorInterpPeriod * 0.5)
		}
		self.config = config
	}

	func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

	func draw(in view: MTKView) {
		let now = CACurrentMediaTime()
		if let last = lastDrawTime {
			let dt = min(max(Float(now - last), 0), 0.1)
			if dt > 0 { advance(by: dt) }
		}
		lastDrawTime = now
		let size = view.drawableSize
		guard size.width >= 1, size.height >= 1 else { return }
		var uniforms = makeUniforms(size: size)
		guard let cmd = commandQueue.makeCommandBuffer(),
			  let drawable = view.currentDrawable,
			  let rpd = view.currentRenderPassDescriptor else { return }
		rpd.colorAttachments[0].loadAction = .dontCare
		guard let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }
		enc.setRenderPipelineState(pipelineState)
		withUnsafeBytes(of: &uniforms) { if let base = $0.baseAddress { enc.setFragmentBytes(base, length: $0.count, index: 0) } }
		enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
		enc.endEncoding(); cmd.present(drawable); cmd.commit()
	}

	/// Substepped symplectic Euler for spring(stiffness = 35, dampingRatio = 0.9): h <= 1/60s avoids sign-flip ringing.
	static func stepSpring(stage: inout Float, velocity: inout Float, target: Float, dt: Float) {
		guard dt.isFinite, dt > 0 else { return }
		let stiffness: Float = 35, damping: Float = 2 * 0.9 * sqrt(stiffness)
		let steps = max(1, Int(ceil(dt / (1.0 / 60.0)))), h = dt / Float(steps)
		for _ in 0..<steps {
			velocity += (-stiffness * (stage - target) - damping * velocity) * h
			stage += velocity * h
		}
	}

	private func advance(by dt: Float) {
		time += dt
		if time >= nextStageTime { targetStage += 1; nextStageTime += max(config.colorInterpPeriod, 0.1) * 0.5 }
		Self.stepSpring(stage: &stage, velocity: &velocity, target: targetStage, dt: dt)
		frameCounter &+= 1
		if frameCounter % 60 == 0 { persistState() }
	}

	/// 16-byte aligned fixed uniform buffer: zero per-frame heap alloc & hoisted blob trig.
	private struct FlowingUniforms {
		var meta0, meta1, c0, c1, c2, c3, g0, g1, g2, g3, b0, b1, b2, b3: SIMD4<Float>
	}

	private static func computeBlob(_ i: Int, t: Float, aspect: Float) -> SIMD4<Float> {
		let fi = Float(i), a1 = t * 0.16 + fi * 1.9, a2 = t * 0.09 + fi * 4.1, a3 = t * 0.055 + fi * 2.7
		let px = (0.5 + 0.27 * cos(fi * 1.5707964 + 0.65) + sin(a1) * 0.17 + sin(a2) * 0.10) * aspect
		let py = 0.5 + 0.31 * sin(fi * 1.5707964 + 0.35) + cos(a1 * 0.83 + fi) * 0.14 + cos(a3) * 0.10
		let r = 0.56 + 0.12 * sin(t * (0.07 + fi * 0.011) + fi * 2.3)
		return SIMD4(px, py, 1.0 / (r * r), 0)
	}

	private func makeUniforms(size: CGSize) -> FlowingUniforms {
		let w = Float(max(size.width, 1)), h = Float(max(size.height, 1)), aspect = w / h
		let cfg = config, gf = cfg.gradientFloats, st = stage, t = time
		let g: (Int) -> SIMD4<Float> = { SIMD4(gf[$0*4], gf[$0*4+1], gf[$0*4+2], gf[$0*4+3]) }
		let c: (Int) -> SIMD4<Float> = { cfg.cycleBlobSIMD(at: st, index: $0) }
		let b: (Int) -> SIMD4<Float> = { Self.computeBlob($0, t: t, aspect: aspect) }
		return FlowingUniforms(
			meta0: SIMD4(1.0 / w, 1.0 / h, t, cfg.saturateOffset), meta1: SIMD4(cfg.lightOffset, aspect, 0, 0),
			c0: c(0), c1: c(1), c2: c(2), c3: c(3), g0: g(0), g1: g(1), g2: g(2), g3: g(3), b0: b(0), b1: b(1), b2: b(2), b3: b(3)
		)
	}

	static let shaderSource = """
	#include <metal_stdlib>
	using namespace metal;
	struct FlowingUniforms { float4 meta0, meta1, colors[4], gradient[4], blobs[4]; };
	static float hash21(float2 p) {
		float3 p3 = fract(float3(p.x, p.y, p.x) * 0.13);
		p3 += dot(p3, p3.yzx + 3.333);
		return fract((p3.x + p3.y) * p3.z);
	}
	static float perlin(float2 x) {
		float2 i = floor(x), f = fract(x), u = f * f * (3.0 - 2.0 * f);
		float a = hash21(i), b = hash21(i + float2(1, 0)), c = hash21(i + float2(0, 1)), d = hash21(i + float2(1, 1));
		return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
	}
	static half gradientNoise(float2 uv) { return half(fract(52.9829189 * fract(dot(uv, float2(0.06711056, 0.00583715))))); }
	static half3 sampleGradient(constant float4 *g, half y) {
		half s = clamp(y, 0.0h, 1.0h) * 3.0h; int idx = min(int(s), 2);
		return mix(half3(g[idx].rgb), half3(g[idx + 1].rgb), s - half(idx));
	}
	vertex float4 flowingVertex(uint id [[vertex_id]]) {
		float2 pos[3] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
		return float4(pos[id], 0.0, 1.0);
	}
	fragment half4 flowingFragment(float4 position [[position]], constant FlowingUniforms &u [[buffer(0)]]) {
		float t = u.meta0.z, aspect = u.meta1.y;
		float2 fragUv = position.xy * u.meta0.xy, vUv = float2(fragUv.x, 1.0 - fragUv.y);
		float2 warp = float2(perlin(vUv * 2.3 + float2(t * 0.05, -t * 0.04)), perlin(vUv * 2.3 + float2(7.3 - t * 0.045, 3.1 + t * 0.05))) - 0.5;
		float2 uv = float2(vUv.x * aspect, vUv.y) + warp * 0.12;
		half3 col = half3(0.0h); half wsum = 0.0h;
		for (int i = 0; i < 4; i++) {
			float4 b = u.blobs[i]; float2 diff = uv - b.xy;
			half w = half(fast::exp(-dot(diff, diff) * b.z));
			col += half3(u.colors[i].rgb) * w; wsum += w;
		}
		col /= max(wsum, 1.0e-4h);
		half a0 = half(u.colors[0].a);
		half alpha = clamp(a0 + (1.0h - a0) * (1.0h - half(fast::exp(-float(wsum) * 0.9))), 0.0h, 1.0h);
		half fn = half(smoothstep(0.0, 1.0, perlin(vUv * 1.6 + float2(-t * 0.06, -t * 0.05))));
		// Exact algebraic HSV saturation reduction: RGB(h, s*(1-k), v) == mix(rgb, vec3(v), k)
		half v = max(col.r, max(col.g, col.b));
		col = mix(col, half3(v), fn * half(u.meta0.w)) + fn * half(u.meta1.x) + (6.0h / 255.0h) * gradientNoise(position.xy) - (3.0h / 255.0h);
		return half4(mix(sampleGradient(u.gradient, half(fragUv.y)), col, alpha), 1.0h);
	}
	"""
}
