import SwiftUI

enum GlassSurfaceStyle {
    static let lightFaceOpacity = 0.10
    static let darkFaceOpacity = 0.14
    static let lightHighlightOpacity = 0.58
    static let darkHighlightOpacity = 0.28

    static func faceOpacity(dark: Bool) -> Double {
        dark ? darkFaceOpacity : lightFaceOpacity
    }

    static func highlightOpacity(dark: Bool) -> Double {
        dark ? darkHighlightOpacity : lightHighlightOpacity
    }
}

/// Native iOS 26 Liquid Glass surfaces and convenience modifiers.
struct FloatingGlassSurface<S: Shape>: ViewModifier {
    let shape: S
    var interactive = false
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .compatGlass(interactive: interactive, in: shape)
            .clipShape(shape)
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.22 : 0.09), radius: 12, y: 4)
    }
}

extension View {
    /// Applies a native iOS 26 Liquid Glass capsule surface.
    func liquidGlassCapsule(interactive: Bool = true) -> some View {
        compatGlass(interactive: interactive, in: Capsule())
    }

    /// Applies a native iOS 26 Liquid Glass circular surface.
    func liquidGlassCircle(interactive: Bool = true) -> some View {
        compatGlass(interactive: interactive, in: Circle())
    }

    /// Applies a native iOS 26 Liquid Glass rounded card surface.
    func liquidGlassCard(cornerRadius: CGFloat = Theme.Radius.panel, interactive: Bool = false) -> some View {
        compatGlass(interactive: interactive, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    /// Claims touches inside floating chrome outlines so underlying scroll rows do not receive stray taps.
    func blocksTouchPassThrough(in shape: some Shape) -> some View {
        background {
            shape.fill(Color.clear)
                .contentShape(shape)
                .accessibilityHidden(true)
        }
    }
}
