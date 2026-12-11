import XCTest
import UIKit
import SwiftUI
import Metal
@testable import MGAide

final class AlbumPaletteTests: XCTestCase {
	func testLightTuningClampsBrightnessIntoBand() {
		let samples = [
			RGBColor(r: 0, g: 0, b: 0),
			RGBColor(r: 1, g: 1, b: 1),
			RGBColor(r: 0.9, g: 0.1, b: 0.1),
			RGBColor(r: 0.1, g: 0.3, b: 0.8)
		]
		for sample in samples {
			let tuned = AlbumPalette.tunedColor(sample, isDark: false)
			XCTAssertGreaterThanOrEqual(tuned.hsv.v, 0.83)
			XCTAssertLessThanOrEqual(tuned.hsv.v, 0.96)
		}
	}

	func testDarkTuningClampsBrightnessIntoBand() {
		let samples = [
			RGBColor(r: 0, g: 0, b: 0),
			RGBColor(r: 1, g: 1, b: 1),
			RGBColor(r: 0.2, g: 0.7, b: 0.4),
			RGBColor(r: 0.9, g: 0.6, b: 0.1)
		]
		for sample in samples {
			let tuned = AlbumPalette.tunedColor(sample, isDark: true)
			XCTAssertGreaterThanOrEqual(tuned.hsv.v, 0.29)
			XCTAssertLessThanOrEqual(tuned.hsv.v, 0.46)
		}
	}

	func testFlowingColorsExtractsFourColorsFromColorfulCover() {
		let image = makeColorfulTestImage()
		guard let colors = AlbumPalette.flowingColors(from: image, isDark: false) else {
			return XCTFail("expected palette from colorful cover")
		}
		XCTAssertEqual(colors.count, 4)
		for color in colors {
			let value = RGBColor(color).hsv.v
			XCTAssertGreaterThanOrEqual(value, 0.82)
			XCTAssertLessThanOrEqual(value, 0.96)
		}
	}

	func testFlowingColorsDarkUsesDarkBand() {
		let image = makeColorfulTestImage()
		guard let colors = AlbumPalette.flowingColors(from: image, isDark: true) else {
			return XCTFail("expected palette from colorful cover")
		}
		XCTAssertEqual(colors.count, 4)
		for color in colors {
			let value = RGBColor(color).hsv.v
			XCTAssertGreaterThanOrEqual(value, 0.28)
			XCTAssertLessThanOrEqual(value, 0.47)
		}
	}

	func testFlowingColorsReturnsNilWhenCoverHasNoUsableColors() {
		let renderer = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40))
		let image = renderer.image { context in
			UIColor.black.setFill()
			context.cgContext.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
		}
		XCTAssertNil(AlbumPalette.flowingColors(from: image, isDark: false))
	}

	private func makeColorfulTestImage(size: CGFloat = 80) -> UIImage {
		let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
		return renderer.image { context in
			let colors: [UIColor] = [
				UIColor(red: 0.85, green: 0.15, blue: 0.15, alpha: 1),
				UIColor(red: 0.15, green: 0.75, blue: 0.25, alpha: 1),
				UIColor(red: 0.15, green: 0.25, blue: 0.90, alpha: 1),
				UIColor(red: 0.95, green: 0.80, blue: 0.10, alpha: 1)
			]
			let half = size / 2
			for (index, color) in colors.enumerated() {
				color.setFill()
				context.cgContext.fill(CGRect(
					x: CGFloat(index % 2) * half,
					y: CGFloat(index / 2) * half,
					width: half,
					height: half
				))
			}
		}
	}
}

final class FlowingBackgroundConfigTests: XCTestCase {
	func testLightPresetMatchesAndroid() {
		let config = FlowingBackgroundConfig.make(
			colors: FlowingBackgroundConfig.defaultPalette,
			isDark: false,
			isTablet: false
		)
		XCTAssertEqual(config.colorInterpPeriod, 5)
		XCTAssertEqual(config.lightOffset, 0.1, accuracy: 0.0001)
		XCTAssertEqual(config.saturateOffset, 0.2, accuracy: 0.0001)
		XCTAssertEqual(config.blobs1.count, 4)
		for blob in config.blobs1 {
			XCTAssertEqual(blob.w, 0.8, accuracy: 0.0001)
		}
		XCTAssertEqual(config.gradientFloats.count, 16)
		XCTAssertEqual(config.baseColors.count, 4)
	}

	func testDarkPresetMatchesAndroid() {
		let config = FlowingBackgroundConfig.make(
			colors: FlowingBackgroundConfig.defaultPalette,
			isDark: true,
			isTablet: false
		)
		XCTAssertEqual(config.colorInterpPeriod, 8)
		XCTAssertEqual(config.lightOffset, 0, accuracy: 0.0001)
		XCTAssertEqual(config.saturateOffset, 0.17, accuracy: 0.0001)
		for blob in config.blobs1 {
			XCTAssertEqual(blob.w, 0.7, accuracy: 0.0001)
		}
	}

	func testTabletPresetMatchesAndroid() {
		let light = FlowingBackgroundConfig.make(
			colors: FlowingBackgroundConfig.defaultPalette,
			isDark: false,
			isTablet: true
		)
		XCTAssertEqual(light.colorInterpPeriod, 7)
		XCTAssertEqual(light.saturateOffset, 0.2, accuracy: 0.0001)
		XCTAssertEqual(light.lightOffset, 0.1, accuracy: 0.0001)

		let dark = FlowingBackgroundConfig.make(
			colors: FlowingBackgroundConfig.defaultPalette,
			isDark: true,
			isTablet: true
		)
		XCTAssertEqual(dark.colorInterpPeriod, 7)
		XCTAssertEqual(dark.saturateOffset, 0, accuracy: 0.0001)
		XCTAssertEqual(dark.lightOffset, 0, accuracy: 0.0001)
	}

	func testCycleColorsInterpolatesAndWraps() {
		let config = FlowingBackgroundConfig.make(
			colors: FlowingBackgroundConfig.defaultPalette,
			isDark: false,
			isTablet: false
		)
		XCTAssertEqual(config.cycleColors(at: 0), config.blobs1)
		XCTAssertEqual(config.cycleColors(at: 1), config.blobs2)
		XCTAssertEqual(config.cycleColors(at: 2), config.blobs3)
		XCTAssertEqual(config.cycleColors(at: 3), config.blobs1)

		let mid = config.cycleColors(at: 0.5)
		for index in 0..<4 {
			XCTAssertEqual(
				mid[index].x,
				(config.blobs1[index].x + config.blobs2[index].x) / 2,
				accuracy: 0.00001
			)
			XCTAssertEqual(
				mid[index].y,
				(config.blobs1[index].y + config.blobs2[index].y) / 2,
				accuracy: 0.00001
			)
		}
	}

	func testMakePadsShortPaletteAndFallsBackWhenEmpty() {
		let padded = FlowingBackgroundConfig.make(colors: [.red], isDark: false, isTablet: false)
		XCTAssertEqual(padded.baseColors.count, 4)
		XCTAssertEqual(padded.blobs1.count, 4)

		let fallback = FlowingBackgroundConfig.make(colors: [], isDark: false, isTablet: false)
		XCTAssertEqual(fallback.baseColors.count, 4)
		XCTAssertEqual(fallback.blobs1.count, 4)
	}

	func testShaderCompilesAtRuntime() throws {
		guard MTLCreateSystemDefaultDevice() != nil else {
			throw XCTSkip("Metal unavailable on this host")
		}
		XCTAssertTrue(
			FlowingBackgroundRenderer.isShaderAvailable,
			"runtime Metal shader must compile"
		)
	}

	func testTargetDrawableSizeReducesPixelLoadAcrossPhonesAndTablets() {
		// iPhone 12 Pro (390x844 pt @ 3x = 1170x2532) -> 195x422 (36x fewer pixels)
		let phone = FlowingBackgroundRenderer.targetDrawableSize(for: CGSize(width: 390, height: 844))
		XCTAssertEqual(phone, CGSize(width: 195, height: 422))
		// iPad Pro 12.9" (1024x1366 pt @ 2x = 2048x2732) -> 256x342 (short edge capped at 256px)
		let tablet = FlowingBackgroundRenderer.targetDrawableSize(for: CGSize(width: 1024, height: 1366))
		XCTAssertEqual(tablet, CGSize(width: 256, height: 342))
		// Degenerate / non-finite bounds never produce 0x0 or NaN drawables
		XCTAssertEqual(FlowingBackgroundRenderer.targetDrawableSize(for: .zero), CGSize(width: 1, height: 1))
		XCTAssertEqual(FlowingBackgroundRenderer.targetDrawableSize(for: CGSize(width: CGFloat.nan, height: 800)), CGSize(width: 1, height: 1))
	}

	func testAlgebraicDesaturationMatchesHSVRoundTrip() {
		let samples: [(Float, Float, Float)] = [(0.9, 0.2, 0.4), (0.1, 0.8, 0.5), (0.3, 0.4, 0.95), (0.5, 0.5, 0.5), (0, 0, 0)]
		for (r, g, b) in samples {
			for k: Float in [0, 0.1, 0.2, 0.5, 1.0] {
				let v = max(r, max(g, b))
				let ar = r + (v - r) * k, ag = g + (v - g) * k, ab = b + (v - b) * k
				var hsv = RGBColor(r: r, g: g, b: b).hsv
				hsv.s *= (1 - k)
				let ref = RGBColor(hsv: hsv)
				XCTAssertEqual(ar, ref.r, accuracy: 1e-5)
				XCTAssertEqual(ag, ref.g, accuracy: 1e-5)
				XCTAssertEqual(ab, ref.b, accuracy: 1e-5)
			}
		}
	}
}
