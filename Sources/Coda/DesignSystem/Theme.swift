import SwiftUI

/// Design tokens: color, radius, spacing, layout metrics.
/// Tuned for MusicGo (酷狗概念版) on iOS 26+ Liquid Glass.
enum Theme {
    /// Kugou Concept Edition cyan-blue accent.
    static let accent = Color(red: 0.0, green: 0.706, blue: 1.0) // #00B4FF
    static let accentDeep = Color(red: 0.0, green: 0.533, blue: 0.800) // #0088CC

    /// Shared translucent surface for floating navigation and playback bars.
    static let barMaterial: Material = .regular

    enum LikedMusic {
        static func background(_ scheme: ColorScheme) -> Color {
            Color(uiColor: .systemBackground)
        }
        static func groupedBackground(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color(white: 0.063) : Color(red: 0.945, green: 0.96, blue: 0.98)
        }
        static func surface(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color(red: 0.102, green: 0.114, blue: 0.133) : .white
        }
        static func selection(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color(red: 0.08, green: 0.16, blue: 0.22) : Color(red: 0.91, green: 0.97, blue: 1.0)
        }
        static func accent(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color(red: 0.18, green: 0.78, blue: 1.0) : Color(red: 0.0, green: 0.584, blue: 0.851) // #0095D9
        }
        static let cover = Color(red: 0.12, green: 0.36, blue: 0.52)
    }

    static let accentGradient = LinearGradient(
        colors: [Color(red: 0.15, green: 0.78, blue: 1.0), accentDeep],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )

    enum Radius {
        static let badge: CGFloat = 4
        static let small: CGFloat = 6
        static let standard: CGFloat = 8
        static let large: CGFloat = 12
        /// Playlist and album covers, matching the home cards.
        static let cover: CGFloat = 22
        static let panel: CGFloat = 20
    }

    /// Shared spacing rhythm.
    enum Spacing {
        static let micro: CGFloat = 2
        static let tight: CGFloat = 4
        static let small: CGFloat = 8
        static let control: CGFloat = 12
        static let component: CGFloat = 16
        static let group: CGFloat = 24
        static let phonePage: CGFloat = 20
        static let page: CGFloat = 24
        static let section: CGFloat = 20
        static let largeSection: CGFloat = 24
        static let discoverySection: CGFloat = 32
    }

    /// iOS Dynamic Type roles.
    enum Typography {
        static let pageTitle: Font = .largeTitle.bold()
        static let sectionTitle: Font = .title2.weight(.semibold)
        static let detailTitle: Font = .title2.bold()
        static let cardTitle: Font = .headline
        static let body: Font = .body
        static let trackTitle: Font = .body.weight(.medium)
        static let secondary: Font = .subheadline
        static let caption: Font = .footnote
        static let badge: Font = .caption2.weight(.medium)
    }

    enum Layout {
        static var contentInset: CGFloat {
            UIDevice.current.userInterfaceIdiom == .phone ? Spacing.phonePage : Spacing.page
        }
        static let dividedColumnSpacing: CGFloat = 32
        static let emptyStateInset: CGFloat = 40
        static let controlHeight: CGFloat = 44
        static let detailActionHeight: CGFloat = 56
        static let trackRowHeight: CGFloat = 64
        static let trackArtworkSize: CGFloat = 48
        static let trackRowHorizontalInset = Spacing.control
        static var trackListInset: CGFloat { contentInset - trackRowHorizontalInset }
        static let homeSongColumnWidth: CGFloat = 357
        static let cardSize: CGFloat = 178
        static func fittedShelfCardSize(availableWidth: CGFloat, leadingInset: CGFloat, spacing: CGFloat = 16) -> CGFloat {
            let usableWidth = availableWidth - leadingInset - spacing
            let visibleCount = max(1, Int(ceil((usableWidth + spacing) / (cardSize + spacing))))
            return max(1, (usableWidth - CGFloat(visibleCount - 1) * spacing) / CGFloat(visibleCount))
        }
        static let coverShelfHeight: CGFloat = cardSize + 96
        static let sidebarWidth: CGFloat = 332
        static let playerBarHeight: CGFloat = 64
        static let playerBarHorizontalMargin: CGFloat = 16
        static let playerBarProgressMinimumWidth: CGFloat = 720
        static let playerBarBottomMargin: CGFloat = 10
        static var playerChromeClearance: CGFloat { playerBarHeight + playerBarBottomMargin }
        static let scrollBreathingMargin: CGFloat = 8

        static let iPadPlayerBarHeight = playerBarHeight
        static let iPadPlayerBarHorizontalMargin = playerBarHorizontalMargin
        static let iPadPlayerBarBottomMargin = playerBarBottomMargin
        static let iPadChromeCornerRadius: CGFloat = 26
        static var iPadPlayerChromeClearance: CGFloat {
            iPadPlayerBarHeight + iPadPlayerBarBottomMargin
        }

        enum FloatingChrome {
            static let tabBarHeight: CGFloat = 64
            static let miniPlayerHeight: CGFloat = 52
            static let horizontalMargin: CGFloat = 12
            static let barSpacing: CGFloat = 8
            static let bottomMargin: CGFloat = 6
            static let extraPadding: CGFloat = 12
            static var tabBarClearance: CGFloat { tabBarHeight + bottomMargin + extraPadding }
            static var fullChromeClearance: CGFloat { miniPlayerHeight + barSpacing + tabBarHeight + bottomMargin + extraPadding }
        }
        static let minWindowHeight: CGFloat = 640
        static let defaultWindowWidth: CGFloat = 1200
        static let defaultWindowHeight: CGFloat = 780
    }
}

/// Motion tokens.
enum AppAnimation {
    static let quick = Animation.easeOut(duration: 0.15)
    static let standard = Animation.easeInOut(duration: 0.25)
    static let smooth = Animation.easeInOut(duration: 0.35)
    static let spring = Animation.spring(response: 0.35, dampingFraction: 0.7)
    static let bouncy = Animation.spring(response: 0.4, dampingFraction: 0.6)
    static let snappy = Animation.spring(response: 0.25, dampingFraction: 0.8)

    static let staggerDelay = 0.04
    static let maxStaggerDelay = 0.4

    static func stagger(for index: Int) -> Double {
        min(Double(index) * staggerDelay, maxStaggerDelay)
    }
}

extension View {
    func compatScrollClipDisabled() -> some View {
        scrollClipDisabled()
    }

    func compatHiddenToolbarBackground() -> some View {
        toolbarBackgroundVisibility(.hidden, for: .automatic)
    }

    /// Native iOS 26 Liquid Glass surface, falling back to solid background when Reduce Transparency is active.
    func compatGlass(interactive: Bool = false, in shape: some Shape) -> some View {
        modifier(CompatibleGlassSurface(shape: shape, interactive: interactive))
    }
}

private struct CompatibleGlassSurface<S: Shape>: ViewModifier {
    let shape: S
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(Platform.windowBackgroundColor, in: shape)
        } else {
            content.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        }
    }
}
