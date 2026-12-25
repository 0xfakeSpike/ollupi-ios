import SwiftUI
import OllupiProtocol

// The iOS side of the desktop design language (ollupi-desktop/packages/ui/DESIGN.md,
// Dusk theme). Views use these semantic names only, so values match
// packages/ui/src/theme.css across both apps.
//
// - Ink is the colour of actions: send, primary buttons, links, progress.
// - The signal (sunset red) only ever means "this needs you": approvals,
//   questions, waiting status. Failure is the cooler `danger`.
// - Success is the normal state and is not coloured.
// - Blocks are separated by clean elevation, fills, and space.

// MARK: - Colour

extension Color {
    fileprivate static func theme(
        _ light: UInt32,
        _ dark: UInt32,
        highLight: UInt32? = nil,
        highDark: UInt32? = nil,
        lightAlpha: CGFloat = 1,
        darkAlpha: CGFloat = 1,
        highLightAlpha: CGFloat? = nil,
        highDarkAlpha: CGFloat? = nil
    ) -> Color {
        Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let isHigh = traits.accessibilityContrast == .high
            let value = isDark ? (isHigh ? (highDark ?? dark) : dark) : (isHigh ? (highLight ?? light) : light)
            let alpha = isDark ? (isHigh ? (highDarkAlpha ?? darkAlpha) : darkAlpha) : (isHigh ? (highLightAlpha ?? lightAlpha) : lightAlpha)
            return UIColor(red: CGFloat((value >> 16) & 255) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255,
                           alpha: alpha)
        })
    }

    // Exact refined Dusk tokens from ollupi-desktop/packages/ui/src/theme.css.
    static let duskCanvas = theme(0xfbfafc, 0x191723)
    static let duskCard = theme(0xffffff, 0x2e2a3f)
    static let duskBubble = theme(0xebe7f0, 0x282438)
    static let duskGround = theme(0xebe8f0, 0x111019)
    static let duskSurface = theme(0xece8ef, 0x232030)
    static let duskLine = theme(0x26222f, 0xece8f4, lightAlpha: 0.085, darkAlpha: 0.15, highLightAlpha: 0.22, highDarkAlpha: 0.28)
    static let duskText = theme(0x26222f, 0xece8f4, highLight: 0x16131c, highDark: 0xffffff)
    static let duskMuted = theme(0x504a5b, 0xb6b0c4, highLight: 0x342f3d, highDark: 0xd8d2e6)
    static let duskInk = theme(0x3d3768, 0xd6ccf6, highLight: 0x26204d, highDark: 0xe9e3ff)
    static let duskOnInk = theme(0xf6f3fb, 0x1d1830)
    static let duskAccent = theme(0xa63d24, 0xf2947a, highLight: 0x852b16, highDark: 0xffb39e)
    static let duskLilac = theme(0xdfd9ec, 0x2a263d)
    static let duskPeach = theme(0xf9e2d8, 0x3b2626)
    static let duskBlue = theme(0xd7e0ec, 0x222a3a)
}

/// Clean directional twilight wash behind login and welcome screens:
/// removes the muddy overlapping radial blobs and tiled paper grain.
struct DuskGround: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        LinearGradient(
            colors: scheme == .dark
                ? [Color(red: 0x17 / 255, green: 0x15 / 255, blue: 0x22 / 255),
                   Color(red: 0x12 / 255, green: 0x11 / 255, blue: 0x1b / 255),
                   Color(red: 0x1c / 255, green: 0x19 / 255, blue: 0x2b / 255)]
                : [Color(red: 0xf6 / 255, green: 0xf4 / 255, blue: 0xf7 / 255),
                   Color(red: 0xf1 / 255, green: 0xee / 255, blue: 0xf4 / 255),
                   Color(red: 0xeb / 255, green: 0xe8 / 255, blue: 0xf2 / 255)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Floating glass capsule chrome matching native iOS restraint.
/// Paired with `EdgeFadeMask` so scrolled text never clashes behind pills.
struct GlassChromeModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var cornerRadius: CGFloat? = nil

    func body(content: Content) -> some View {
        let shadowOpacity = scheme == .dark ? 0.28 : 0.06
        if let cornerRadius {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            if reduceTransparency {
                content
                    .background(Color.duskCard, in: shape)
                    .overlay(shape.strokeBorder(Color.duskLine, lineWidth: 0.8))
                    .shadow(color: .black.opacity(shadowOpacity), radius: 10, y: 3)
            } else {
                content
                    .background(.ultraThinMaterial, in: shape)
                    .overlay(shape.strokeBorder(Color.duskLine, lineWidth: 0.8))
                    .shadow(color: .black.opacity(shadowOpacity), radius: 10, y: 3)
            }
        } else {
            if reduceTransparency {
                content
                    .background(Color.duskCard, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.duskLine, lineWidth: 0.8))
                    .shadow(color: .black.opacity(shadowOpacity), radius: 10, y: 3)
            } else {
                content
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.duskLine, lineWidth: 0.8))
                    .shadow(color: .black.opacity(shadowOpacity), radius: 10, y: 3)
            }
        }
    }
}

extension View {
    func duskGlassChrome(cornerRadius: CGFloat? = nil) -> some View {
        modifier(GlassChromeModifier(cornerRadius: cornerRadius))
    }
}

/// Soft vertical gradient wash behind floating top/bottom toolbars
/// so scrolling content fades cleanly instead of tangling with icons.
struct TopFadeWash: View {
    var height: CGFloat = 28
    var body: some View {
        LinearGradient(
            colors: [Color.duskCanvas, Color.duskCanvas.opacity(0.92), Color.duskCanvas.opacity(0)],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: height)
        .allowsHitTesting(false)
    }
}

/// Numbered circular step badge used in calm onboarding & pairing guides.
struct StepBadge: View {
    let number: Int
    var body: some View {
        Text("\(number)")
            .font(.caption2.weight(.bold))
            .monospacedDigit()
            .foregroundStyle(Color.duskMuted)
            .frame(width: 22, height: 22)
            .background(Color.duskSurface, in: Circle())
    }
}
