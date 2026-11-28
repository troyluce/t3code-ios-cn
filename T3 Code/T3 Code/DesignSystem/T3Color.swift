import Foundation
import SwiftUI
import UIKit

struct T3PaletteVariant {
    let canvas: String
    let surface: String
    let surfaceRaised: String
    let sidebar: String
    let text: String
    let textMuted: String
    let border: String
    let accent: String
    let messageSurface: String
    let codeBackground: String
    let terminalBackground: String
    let terminalForeground: String
}

enum T3ThemePalette {
    static func currentTheme() -> MobileThemeID {
        let raw = UserDefaults.standard.string(forKey: "mobileThemeId") ?? MobileThemeID.t3Code.rawValue
        return MobileThemeID(rawValue: raw) ?? .t3Code
    }

    static func palette(for theme: MobileThemeID) -> (light: T3PaletteVariant, dark: T3PaletteVariant) {
        switch theme {
        case .t3Code:
            return (
                light: T3PaletteVariant(
                    canvas: "#fcfcfc", surface: "#ffffff", surfaceRaised: "#f4f4f5", sidebar: "#fafafa",
                    text: "#27272a", textMuted: "#71717b", border: "#e4e4e7", accent: "#1b4ed8",
                    messageSurface: "#f4f4f5", codeBackground: "#f4f4f5",
                    terminalBackground: "#fcfcfc", terminalForeground: "#27272a"
                ),
                dark: T3PaletteVariant(
                    canvas: "#0a0a0a", surface: "#111111", surfaceRaised: "#18181b", sidebar: "#000000",
                    text: "#f5f5f5", textMuted: "#818181", border: "#222225", accent: "#346bf1",
                    messageSurface: "#19191c", codeBackground: "#141416",
                    terminalBackground: "#0a0a0a", terminalForeground: "#f5f5f5"
                )
            )
        case .t3Chat:
            return (
                light: T3PaletteVariant(
                    canvas: "#fdf7fd", surface: "#faf3fb", surfaceRaised: "#f5ecf9", sidebar: "#f2e1f4",
                    text: "#501854", textMuted: "#8d1255", border: "#efbdeb", accent: "#db2777",
                    messageSurface: "#f7def2", codeBackground: "#f5ecf9",
                    terminalBackground: "#fdf7fd", terminalForeground: "#501854"
                ),
                dark: T3PaletteVariant(
                    canvas: "#1f1a24", surface: "#29232d", surfaceRaised: "#312938", sidebar: "#171018",
                    text: "#f9f8fb", textMuted: "#e7d0dd", border: "#362f3d", accent: "#db2777",
                    messageSurface: "#32273a", codeBackground: "#231d29",
                    terminalBackground: "#1f1a24", terminalForeground: "#f9f8fb"
                )
            )
        case .grove:
            return (
                light: T3PaletteVariant(
                    canvas: "#f3f7f4", surface: "#ffffff", surfaceRaised: "#e8f1ec", sidebar: "#e2ede7",
                    text: "#241523", textMuted: "#6e696f", border: "#cbd5d1", accent: "#1b7d50",
                    messageSurface: "#cce1d7", codeBackground: "#e9f0ec",
                    terminalBackground: "#f3f7f4", terminalForeground: "#241523"
                ),
                dark: T3PaletteVariant(
                    canvas: "#1b2821", surface: "#23332a", surfaceRaised: "#2d4035", sidebar: "#16211b",
                    text: "#fffaff", textMuted: "#9da5a2", border: "#36654c", accent: "#69d69a",
                    messageSurface: "#2f5641", codeBackground: "#213028",
                    terminalBackground: "#1b2821", terminalForeground: "#fffaff"
                )
            )
        case .ocean:
            return (
                light: T3PaletteVariant(
                    canvas: "#f5f7f8", surface: "#ffffff", surfaceRaised: "#eaf0f4", sidebar: "#e4ecf2",
                    text: "#241523", textMuted: "#6b6a75", border: "#cdd6df", accent: "#1d6fb8",
                    messageSurface: "#d2e2ee", codeBackground: "#ebf0f4",
                    terminalBackground: "#f5f7f8", terminalForeground: "#241523"
                ),
                dark: T3PaletteVariant(
                    canvas: "#17212b", surface: "#1e2b38", surfaceRaised: "#283847", sidebar: "#121a22",
                    text: "#fffaff", textMuted: "#969ca6", border: "#36566f", accent: "#70b9ee",
                    messageSurface: "#2f495f", codeBackground: "#1e2934",
                    terminalBackground: "#17212b", terminalForeground: "#fffaff"
                )
            )
        case .ember:
            return (
                light: T3PaletteVariant(
                    canvas: "#f9f7f5", surface: "#ffffff", surfaceRaised: "#f3eae5", sidebar: "#f3eae5",
                    text: "#241523", textMuted: "#74686f", border: "#ddd2ce", accent: "#ae552a",
                    messageSurface: "#ebdad1", codeBackground: "#f2ece9",
                    terminalBackground: "#f9f7f5", terminalForeground: "#241523"
                ),
                dark: T3PaletteVariant(
                    canvas: "#291e1a", surface: "#342621", surfaceRaised: "#43312a", sidebar: "#211714",
                    text: "#fffaff", textMuted: "#a59996", border: "#664c3f", accent: "#f09a64",
                    messageSurface: "#5d3f2d", codeBackground: "#322520",
                    terminalBackground: "#291e1a", terminalForeground: "#fffaff"
                )
            )
        case .iris:
            return (
                light: T3PaletteVariant(
                    canvas: "#f8f7f9", surface: "#ffffff", surfaceRaised: "#edeaf4", sidebar: "#edeaf4",
                    text: "#241523", textMuted: "#726874", border: "#d6d1de", accent: "#7253b9",
                    messageSurface: "#e0d9ee", codeBackground: "#efecf5",
                    terminalBackground: "#f8f7f9", terminalForeground: "#241523"
                ),
                dark: T3PaletteVariant(
                    canvas: "#1d1929", surface: "#262136", surfaceRaised: "#332c47", sidebar: "#161320",
                    text: "#fffaff", textMuted: "#9690a1", border: "#4d4366", accent: "#9d7df2",
                    messageSurface: "#3f345e", codeBackground: "#242033",
                    terminalBackground: "#1d1929", terminalForeground: "#fffaff"
                )
            )
        }
    }
}

enum T3Color {
    static var primary: Color {
        let p = T3ThemePalette.palette(for: T3ThemePalette.currentTheme())
        return Color(light: Color(hex: p.light.accent), dark: Color(hex: p.dark.accent))
    }

    static let onPrimary = Color.white

    static let success = Color(light: Color(red: 0.05, green: 0.62, blue: 0.42),
                               dark: Color(red: 0.18, green: 0.78, blue: 0.55))
    static let warning = Color(light: Color(red: 0.96, green: 0.62, blue: 0.07),
                               dark: Color(red: 0.99, green: 0.74, blue: 0.21))
    static let danger  = Color(light: Color(red: 0.86, green: 0.20, blue: 0.27),
                               dark: Color(red: 0.98, green: 0.34, blue: 0.38))

    static var surface: Color {
        let p = T3ThemePalette.palette(for: T3ThemePalette.currentTheme())
        return Color(light: Color(hex: p.light.surface), dark: Color(hex: p.dark.canvas))
    }

    static var surfaceElevated: Color {
        let p = T3ThemePalette.palette(for: T3ThemePalette.currentTheme())
        return Color(light: Color(hex: p.light.surface), dark: Color(hex: p.dark.surface))
    }

    static var surfaceMuted: Color {
        let p = T3ThemePalette.palette(for: T3ThemePalette.currentTheme())
        return Color(light: Color(hex: p.light.surfaceRaised), dark: Color(hex: p.dark.surfaceRaised))
    }

    static var surfaceGrouped: Color {
        let p = T3ThemePalette.palette(for: T3ThemePalette.currentTheme())
        return Color(light: Color(hex: p.light.canvas), dark: Color(hex: p.dark.canvas))
    }

    static var userBubble: Color {
        let p = T3ThemePalette.palette(for: T3ThemePalette.currentTheme())
        return Color(light: Color(hex: p.light.messageSurface), dark: Color(hex: p.dark.messageSurface))
    }

    static var codeSurface: Color {
        let p = T3ThemePalette.palette(for: T3ThemePalette.currentTheme())
        return Color(light: Color(hex: p.light.codeBackground), dark: Color(hex: p.dark.codeBackground))
    }

    static var terminalBackground: Color {
        let p = T3ThemePalette.palette(for: T3ThemePalette.currentTheme())
        return Color(light: Color(hex: p.light.terminalBackground), dark: Color(hex: p.dark.terminalBackground))
    }

    static var terminalForeground: Color {
        let p = T3ThemePalette.palette(for: T3ThemePalette.currentTheme())
        return Color(light: Color(hex: p.light.terminalForeground), dark: Color(hex: p.dark.terminalForeground))
    }

    static let textPrimary   = Color(.label)
    static let textSecondary = Color(.secondaryLabel)
    static let textTertiary  = Color(.tertiaryLabel)

    static var separator: Color {
        let p = T3ThemePalette.palette(for: T3ThemePalette.currentTheme())
        return Color(light: Color(hex: p.light.border), dark: Color(hex: p.dark.border))
    }
}

extension Color {
    init(light: Color, dark: Color) {
        self = Color(UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light)
        })
    }

    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r, g, b: Double
        if cleaned.count == 6 {
            r = Double((value >> 16) & 0xFF) / 255.0
            g = Double((value >> 8) & 0xFF) / 255.0
            b = Double(value & 0xFF) / 255.0
        } else {
            r = 0.5; g = 0.5; b = 0.5
        }
        self.init(red: r, green: g, blue: b)
    }
}
