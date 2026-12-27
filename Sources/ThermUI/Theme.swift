import AppKit
import SwiftUI

/// Midnight: deep blue in dark mode, pale blue with white cards in light mode. Every window uses it.
enum Theme {
    static let background = Color.pair(0xEAF1FC, 0x0C1424)
    static let panel = Color.pair(0xFFFFFF, 0x16213A)
    static let hairline = Color.pair(0xD3DDEF, 0x2B3957)
    static let corner: CGFloat = 12

    /// Only ever temperature.
    static let temperature = Color.pair(0xE8590C, 0xE76624)
    /// The main chart color, and its partners in charts with more than one series. Checked for contrast and color blindness against the cards.
    static let load = Color.pair(0x257DE0, 0x338CED)
    static let second = Color.pair(0xD9467F, 0xE05A93)
    static let third = Color.pair(0xBC8100, 0xD19A1A)
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }

    /// Follows the system appearance.
    static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            NSColor(Color(hex: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light))
        })
    }
}
