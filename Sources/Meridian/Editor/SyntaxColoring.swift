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

/// The editor's syntax colours. In light mode each role takes the colour
/// Ayu Light gives the TextMate scope it corresponds to; in dark mode the
/// roles use Ember, Meridian's own muted, warm palette, because Ayu Dark's
/// saturated colours clashed with the darker background (ADR 0043). Plain
/// words, punctuation and operators stay in the text colour (ADR 0003).
enum SyntaxTheme {
    /// Ayu Light's value for light mode with an Ember value for dark mode.
    private static func swatch(_ ayu: Ayu.Swatch, ember: UInt32) -> Ayu.Swatch {
        Ayu.Swatch(light: ayu.light, dark: ember)
    }

    // The comments name the TextMate scope the light colour comes from.
    private static let swatches: [SyntaxRole: Ayu.Swatch] = [
        .keyword: swatch(Ayu.keyword, ember: 0xD99A6CFF),       // keyword, storage
        .string: swatch(Ayu.string, ember: 0xA9B67CFF),         // string
        .literal: swatch(Ayu.operator, ember: 0xC98F80FF),      // markup.inline.raw
        .escape: swatch(Ayu.escape, ember: 0x9DB8A0FF),         // constant.character.escape
        .number: swatch(Ayu.number, ember: 0xD6B877FF),         // constant.numeric
        .constant: swatch(Ayu.number, ember: 0xD6B877FF),       // constant.language
        .property: swatch(Ayu.tag, ember: 0xC9BFAEFF),          // entity.name.tag (YAML keys), support.type.property-name
        .type: swatch(Ayu.entity, ember: 0x8FB0B5FF),           // entity.name (block labels, tables)
        .function: swatch(Ayu.function, ember: 0xDDBB8AFF),     // entity.name.function
        .variable: swatch(Ayu.member, ember: 0xC98F80FF),       // variable.member (interpolations)
        .label: swatch(Ayu.decorator, ember: 0xDDBB8AFF),       // anchors and aliases
        .heading: swatch(Ayu.string, ember: 0xD99A6CFF),        // markup.heading
        .link: swatch(Ayu.tag, ember: 0x8FB0B5FF),              // markup.underline.link
        .comment: swatch(Ayu.comment, ember: 0x7A7168FF),       // comment
    ]

    @MainActor private static let colors: [SyntaxRole: NSColor] = swatches.mapValues(\.color)

    @MainActor static func color(for role: SyntaxRole) -> NSColor? { colors[role] }
}
