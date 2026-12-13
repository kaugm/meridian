import AppKit
import SwiftTerm

/// The color scheme of Terminal.app's default profile, read from its
/// preferences, so the embedded terminal looks like the user's Terminal.
/// Copied from vtx.
///
/// Colors the profile doesn't define fall back to what Terminal.app itself
/// uses: the Basic profile's appearance-aware system colors and Terminal's
/// built-in ANSI palette. Dynamic colors are resolved against the view's
/// light or dark appearance when applied (`TerminalSessionView`).
struct TerminalProfile {
    enum CursorShape {
        case block
        case underline
        case bar
    }

    let name: String?
    let background: NSColor
    let foreground: NSColor
    let cursor: NSColor
    let selection: NSColor
    /// 16 entries: 8 normal, 8 bright.
    let ansi: [NSColor]
    let cursorShape: CursorShape
    let cursorBlink: Bool

    /// Read once; Terminal.app's preferences rarely change while Meridian runs.
    @MainActor static let current = load()

    private static let ansiKeys = ["Black", "Red", "Green", "Yellow", "Blue", "Magenta", "Cyan", "White"]

    /// Terminal.app's built-in ANSI colors (used when a profile has none).
    private static let builtinANSI: [(Int, Int, Int)] = [
        (0, 0, 0), (194, 54, 33), (37, 188, 36), (173, 173, 39),
        (73, 46, 225), (211, 56, 211), (51, 187, 200), (203, 204, 205),
        (129, 131, 131), (252, 57, 31), (49, 231, 34), (234, 236, 35),
        (88, 51, 255), (249, 53, 248), (20, 240, 240), (233, 235, 235),
    ]

    private static func load() -> TerminalProfile {
        let prefs = UserDefaults(suiteName: "com.apple.Terminal")
        let name = prefs?.string(forKey: "Default Window Settings")
        let all = prefs?.dictionary(forKey: "Window Settings")
        let profile = name.flatMap { all?[$0] as? [String: Any] } ?? [:]

        func color(_ key: String) -> NSColor? {
            guard let data = profile[key] as? Data else { return nil }
            return (try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSColor.self, from: data))?
                .withAlphaComponent(1)   // no window transparency
        }

        let names = ansiKeys.map { "ANSI\($0)Color" } + ansiKeys.map { "ANSIBright\($0)Color" }
        let ansi = names.enumerated().map { index, key in
            color(key) ?? {
                let (r, g, b) = builtinANSI[index]
                return NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
            }()
        }

        // Terminal.app: 0 = block, 1 = underline, 2 = vertical bar.
        let shape: CursorShape = switch profile["CursorType"] as? Int ?? 0 {
        case 1: .underline
        case 2: .bar
        default: .block
        }

        return TerminalProfile(
            name: name,
            background: color("BackgroundColor") ?? .textBackgroundColor,
            foreground: color("TextColor") ?? .textColor,
            cursor: color("CursorColor") ?? NSColor(srgbRed: 0.573, green: 0.573, blue: 0.573, alpha: 1),
            selection: color("SelectionColor") ?? .selectedTextBackgroundColor,
            ansi: ansi,
            cursorShape: shape,
            cursorBlink: profile["CursorBlink"] as? Bool ?? false)
    }

    /// SwiftTerm's cursor style for the profile's shape and blink.
    var cursorStyle: CursorStyle {
        switch (cursorShape, cursorBlink) {
        case (.block, true): .blinkBlock
        case (.block, false): .steadyBlock
        case (.underline, true): .blinkUnderline
        case (.underline, false): .steadyUnderline
        case (.bar, true): .blinkBar
        case (.bar, false): .steadyBar
        }
    }
}

extension NSColor {
    /// A concrete sRGB color for this (possibly dynamic) color under `appearance`.
    func resolved(for appearance: NSAppearance) -> NSColor {
        var out = self
        appearance.performAsCurrentDrawingAppearance {
            out = self.usingColorSpace(.sRGB) ?? self
        }
        return out
    }

    /// The color as SwiftTerm's 16-bit-per-channel color.
    var terminalColor: SwiftTerm.Color {
        let color = usingColorSpace(.sRGB) ?? self
        return SwiftTerm.Color(red: UInt16(color.redComponent * 65535),
                               green: UInt16(color.greenComponent * 65535),
                               blue: UInt16(color.blueComponent * 65535))
    }
}
