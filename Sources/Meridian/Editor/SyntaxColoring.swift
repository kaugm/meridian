import AppKit
import MeridianEditor
import MeridianSyntax

/// Connects one buffer's editor to a `SyntaxHighlighter`: passes the
/// editor's changes on and turns highlight roles into colours
/// (`SyntaxTheme`). The two libraries can't see each other (ARCHITECTURE
/// §2), so the app joins them here.
@MainActor
final class SyntaxColoring: TextColoring {
    var invalidate: ((NSRange?) -> Void)?
    let language: SyntaxLanguage
    private let highlighter: SyntaxHighlighter

    init(language: SyntaxLanguage) {
        self.language = language
        highlighter = SyntaxHighlighter(language: language)
        highlighter.onChange = { [weak self] range in self?.invalidate?(range) }
    }

    func textDidReset(_ text: NSString) {
        highlighter.setText(text)
    }

    func text(_ text: NSString, didChange change: TextChange) {
        highlighter.apply(SyntaxEdit(
            location: change.location, oldLength: change.oldLength, newLength: change.newLength,
            start: .init(line: change.start.line, column: change.start.column),
            oldEnd: .init(line: change.oldEnd.line, column: change.oldEnd.column),
            newEnd: .init(line: change.newEnd.line, column: change.newEnd.column)), to: text)
    }

    func colors(in range: NSRange) -> [(range: NSRange, color: NSColor)] {
        highlighter.highlights(in: range).compactMap { highlight in
            SyntaxTheme.color(for: highlight.role).map { (highlight.range, $0) }
        }
    }
}

/// The editor's syntax colours: GitHub's Primer "Light Default" palette,
/// a clean, minimal light theme, with Primer "Dark Default" in dark mode.
/// Few hues, used sparingly: plain words, punctuation and operators stay
/// in the text colour (ADR 0003).
///
/// Every light colour has at least 4.5:1 contrast on the white editor
/// background (WCAG AA for text), as does every dark one on the dark
/// background, so no adjustment is needed.
enum SyntaxTheme {
    /// One colour, as light and dark sRGB hex values.
    private struct Swatch {
        let light: UInt32
        let dark: UInt32
    }

    private static let red = Swatch(light: 0xCF222E, dark: 0xFF7B72)        // keywords
    private static let navy = Swatch(light: 0x0A3069, dark: 0xA5D6FF)       // strings
    private static let blue = Swatch(light: 0x0550AE, dark: 0x79C0FF)       // constants, numbers
    private static let purple = Swatch(light: 0x8250DF, dark: 0xD2A8FF)     // functions
    private static let orange = Swatch(light: 0x953800, dark: 0xFFA657)     // types, variables
    private static let green = Swatch(light: 0x116329, dark: 0x7EE787)      // keys (tags in Primer)
    private static let grey = Swatch(light: 0x6E7781, dark: 0x8B949E)       // comments

    private static let swatches: [SyntaxRole: Swatch] = [
        .keyword: red,
        .string: navy, .literal: navy, .escape: blue,
        .number: blue, .constant: blue, .link: blue, .heading: blue,
        .property: green,
        .type: orange, .variable: orange,
        .function: purple, .label: purple,
        .comment: grey,
    ]

    @MainActor private static let colors: [SyntaxRole: NSColor] = swatches.mapValues { swatch in
        NSColor(name: nil) { appearance in
            rgb(appearance.isDark ? swatch.dark : swatch.light)
        }
    }

    @MainActor static func color(for role: SyntaxRole) -> NSColor? { colors[role] }

    private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
