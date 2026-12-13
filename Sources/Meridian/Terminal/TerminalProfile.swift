import AppKit
import SwiftTerm

/// The embedded terminal's colours and cursor. Colours are ayu's (`Ayu`):
/// the text colour, ayu's ANSI palette and its cursor colour, on the
/// window's one flat background, so the terminal matches the editor. The
/// cursor's shape and blink still come from Terminal.app's default
/// profile, which is the user's own preference rather than a colour.
///
/// Dynamic colours are resolved against the view's light or dark
/// appearance when applied (`TerminalSessionView`).
struct TerminalProfile {
    enum CursorShape {
        case block
        case underline
        case bar
    }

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

    @MainActor private static func load() -> TerminalProfile {
        let prefs = UserDefaults(suiteName: "com.apple.Terminal")
        let name = prefs?.string(forKey: "Default Window Settings")
        let all = prefs?.dictionary(forKey: "Window Settings")
        let profile = name.flatMap { all?[$0] as? [String: Any] } ?? [:]

        // Terminal.app: 0 = block, 1 = underline, 2 = vertical bar.
        let shape: CursorShape = switch profile["CursorType"] as? Int ?? 0 {
        case 1: .underline
        case 2: .bar
        default: .block
        }

        return TerminalProfile(
            background: PaneStyle.backgroundColor,
            foreground: PaneStyle.textColor,
            cursor: PaneStyle.accentColor,
            selection: PaneStyle.textSelectionColor,
            ansi: Ayu.ansi.map(\.color),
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
