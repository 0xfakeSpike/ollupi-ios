import SwiftUI
import OllupiProtocol

// The iOS side of the desktop design language (ollupi-desktop/packages/ui/DESIGN.md,
// Dusk theme). Views use these semantic names only, so a value changes in one place.
//
// - Ink is the colour of actions: send, primary buttons, links, progress.
// - The signal (sunset red) only ever means "this needs you": approvals,
//   questions, the waiting pill. Failure is the cooler `danger`.
// - Success is the normal state and is not coloured.
// - Blocks are separated by fills and space, not by lines and borders.

// MARK: - Colour

extension Color {
    fileprivate static func dusk(_ light: UInt32, _ dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(uiColor: UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((value >> 16) & 255) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255,
                           alpha: traits.userInterfaceStyle == .dark ? darkAlpha : lightAlpha)
        })
    }
}
