import AppKit

/// One change to the editor's text, with line/column positions before and
/// after it, so a parser can move its old tree's nodes (tree-sitter needs
/// both). Columns are UTF-16 units, lines 0-based.
public struct TextChange: Equatable, Sendable {
    public struct Position: Equatable, Sendable {
        public let line: Int
        public let column: Int
    }

    public let location: Int
    public let oldLength: Int
    public let newLength: Int
    public let start: Position
    public let oldEnd: Position
    public let newEnd: Position
}

/// Supplies the colours of the editor's text: syntax highlighting.
///
/// The editor stays ignorant of syntax (it can't import MeridianSyntax,
/// ARCHITECTURE §2); the app plugs a highlighter in through this. The
/// editor reports every change and asks for colours only for the lines
/// TextKit is about to draw. Colours are TextKit 2 *rendering* attributes,
/// so they never touch the text storage, undo, or saving.
@MainActor
public protocol TextColoring: AnyObject {
    /// Set by the editor. Call it with the range whose colours changed, or
    /// nil for all, for example once a background parse finishes.
    var invalidate: ((NSRange?) -> Void)? { get set }
    /// The whole text was replaced. `text` is the live storage string.
    func textDidReset(_ text: NSString)
    /// One change was made; `text` is the live storage string after it.
    func text(_ text: NSString, didChange change: TextChange)
    /// The colours for `range`, in order: a later run wins where runs overlap.
    func colors(in range: NSRange) -> [(range: NSRange, color: NSColor)]
}
