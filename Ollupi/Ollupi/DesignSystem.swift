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
    fileprivate static func theme(_ light: UInt32, _ dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(uiColor: UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((value >> 16) & 255) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255,
                           alpha: traits.userInterfaceStyle == .dark ? darkAlpha : lightAlpha)
        })
    }

    // Exact refined Dusk tokens from ollupi-desktop/packages/ui/src/theme.css.
    static let duskCanvas = theme(0xfbfafc, 0x191723)
    static let duskCard = theme(0xffffff, 0x2e2a3f)
    static let duskBubble = theme(0xebe7f0, 0x282438)
    static let duskGround = theme(0xebe8f0, 0x111019)
    static let duskSurface = theme(0xece8ef, 0x232030)
    static let duskLine = theme(0x26222f, 0xece8f4, lightAlpha: 0.085, darkAlpha: 0.09)
    static let duskText = theme(0x26222f, 0xece8f4)
    static let duskMuted = theme(0x504a5b, 0xb6b0c4)
    static let duskInk = theme(0x3d3768, 0xd6ccf6)
    static let duskOnInk = theme(0xf6f3fb, 0x1d1830)
    static let duskAccent = theme(0xa63d24, 0xf2947a)
    static let duskRadar = theme(0xe3dce6, 0x2d2633)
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
                : [Color(red: 0xf3 / 255, green: 0xef / 255, blue: 0xf2 / 255),
                   Color(red: 0xeb / 255, green: 0xe8 / 255, blue: 0xf1 / 255),
                   Color(red: 0xe3 / 255, green: 0xe0 / 255, blue: 0xee / 255)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
