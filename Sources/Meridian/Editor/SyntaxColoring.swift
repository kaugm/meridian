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

/// The editor's syntax colours: ayu's token colours (`Ayu`), Ayu Light in
/// light mode and Ayu Dark in dark mode. Each role takes the colour ayu
/// gives the TextMate scope it corresponds to; plain words, punctuation
/// and operators stay in the text colour (ADR 0003).
enum SyntaxTheme {
    private static let swatches: [SyntaxRole: Ayu.Swatch] = [
        .keyword: Ayu.keyword,                  // keyword, storage
        .string: Ayu.string,                    // string
        .literal: Ayu.operator,                 // markup.inline.raw
        .escape: Ayu.escape,                    // constant.character.escape
        .number: Ayu.number,                    // constant.numeric
        .constant: Ayu.number,                  // constant.language
        .property: Ayu.tag,                     // entity.name.tag (YAML keys), support.type.property-name
        .type: Ayu.entity,                      // entity.name (block labels, tables)
        .function: Ayu.function,                // entity.name.function
        .variable: Ayu.member,                  // variable.member (interpolations)
        .label: Ayu.decorator,                  // anchors and aliases
        .heading: Ayu.string,                   // markup.heading
        .link: Ayu.tag,                         // markup.underline.link
        .comment: Ayu.comment,                  // comment
    ]

    @MainActor private static let colors: [SyntaxRole: NSColor] = swatches.mapValues(\.color)

    @MainActor static func color(for role: SyntaxRole) -> NSColor? { colors[role] }
}
