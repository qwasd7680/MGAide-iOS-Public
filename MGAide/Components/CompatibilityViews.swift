import SwiftUI

/// Groups Liquid Glass controls on supported systems while preserving their layout on iOS 17.
struct AppGlassEffectContainer<Content: View>: View {
	private let content: Content
	init(@ViewBuilder content: () -> Content) { self.content = content() }
	var body: some View {
		if #available(iOS 26.0, *) { GlassEffectContainer { content } } else { content }
	}
}

extension View {
	@ViewBuilder func appGlassEffect() -> some View {
		if #available(iOS 26.0, *) { glassEffect() } else { background(.regularMaterial, in: Capsule()) }
	}

	@ViewBuilder func appGlassButtonStyle() -> some View {
		if #available(iOS 26.0, *) { buttonStyle(.glass) } else { buttonStyle(.bordered).buttonBorderShape(.capsule) }
	}

	@ViewBuilder func appGlassEffectID<ID: Hashable>(_ id: ID, in namespace: Namespace.ID) -> some View {
		if #available(iOS 26.0, *) { glassEffectID(id, in: namespace) } else { self }
	}
}
