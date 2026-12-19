import AppKit

/// The app's colour scheme: ayu (MIT, © Ike Kurghinyan), Ayu Light for
/// the Light theme and Ayu Dark for the Dark theme (Settings › General,
/// ADR 0034).
///
/// Light values are copied from vscode-ayu's `ayu-light.json`
/// (github.com/ayu-theme/vscode-ayu) and named after the VS Code key they
/// come from. Dark values are copied from the Sublime Text ayu's
/// `ayu-dark.sublime-color-scheme` and `ayu-dark.sublime-theme`
/// (github.com/dempfi/ayu); the comments name the VS Code key, and the
/// Sublime key where it differs, so each can be checked against its source.
/// Sublime has no terminal, so the dark ANSI colours stay vscode-ayu's.
/// The dark background, current line and border are Meridian's own, darker
/// than ayu's, which read as too light.
/// `PaneStyle` (window chrome, editor), `SyntaxTheme` (code) and
/// `TerminalProfile` (the terminal) all read from here, so the window is
/// one scheme throughout. Meridian keeps one flat background (ADR 0006), so
/// the theme's slightly different sidebar, panel and status bar
/// backgrounds are not used: everything sits on `editor.background` (in
/// light mode, `PaneStyle` replaces it with a 0.987 grey, ADR 0010).
enum Ayu {
    /// One colour as light and dark sRGB values, `0xRRGGBBAA`. Which one
    /// shows follows the app's appearance, which `AppModel` pins to the
    /// chosen theme.
    struct Swatch: Sendable {
        let light: UInt32
        let dark: UInt32

        /// An appearance-aware `NSColor`.
        var color: NSColor {
            let light = light, dark = dark
            return NSColor(name: nil) { appearance in
                Ayu.rgba(appearance.isDark ? dark : light)
            }
        }
    }

    // MARK: Workbench

    static let editorBackground = Swatch(light: 0xFCFCFCFF, dark: 0x0A0D12FF)           // dark: darker than ayu's 10141C
    static let editorForeground = Swatch(light: 0x020A12A3, dark: 0xBFBDB6FF)  // dark: foreground
    static let selection = Swatch(light: 0x035BD626, dark: 0x3388FF40)         // editor.selectionBackground; dark: selection
    static let lineHighlight = Swatch(light: 0x021A3C0C, dark: 0x12161EFF)     // editor.lineHighlightBackground; dark: line_highlight (161A24), darkened to match
    static let lineNumber = Swatch(light: 0x021A3C31, dark: 0x5A6378A6)        // editorLineNumber.foreground; dark: gutter_foreground
    static let lineNumberActive = Swatch(light: 0x021A3C62, dark: 0x5A6378FF)  // editorLineNumber.activeForeground; dark: label_control
    static let cursor = Swatch(light: 0xF29718FF, dark: 0xE6B450FF)            // editorCursor.foreground, focusBorder; dark: caret, accent
    static let listSelection = Swatch(light: 0x6B7D8F24, dark: 0x47526633)     // list.activeSelectionBackground; dark: tree_row selected
    static let border = Swatch(light: 0x6B7D8F1F, dark: 0x181C25FF)            // panel.border, sideBar.border; dark: separator tint (1B1F29), darkened to match
    static let vcsAdded = Swatch(light: 0x6CBF43FF, dark: 0x70BF56FF)          // gitDecoration.untracked, editorGutter.added; dark: line_diff_added
    static let vcsModified = Swatch(light: 0x478ACCFF, dark: 0x73B8FFFF)       // gitDecoration.modified, editorGutter.modified; dark: line_diff_modified
    static let vcsRemoved = Swatch(light: 0xFF7383FF, dark: 0xF26D78FF)        // gitDecoration.deleted, editorGutter.deleted; dark: line_diff_deleted
    static let error = Swatch(light: 0xE65050FF, dark: 0xD95757FF)             // editorError.foreground; dark: invalid
    static let warning = Swatch(light: 0xF29718FF, dark: 0xE6B450FF)           // editorWarning.foreground; dark: accent

    // MARK: Syntax (tokenColors)

    // In dark mode code uses `SyntaxTheme`'s Ember values instead (ADR
    // 0043); the dark values here still colour chrome that borrows them
    // (the tab underline and status bar's language name, conflicts).

    static let comment = Swatch(light: 0xADAEB1FF, dark: 0x5A6673FF)
    static let string = Swatch(light: 0x86B300FF, dark: 0xAAD94CFF)            // also markup.heading
    static let escape = Swatch(light: 0x4CBF99FF, dark: 0x95E6CBFF)            // string.regexp, constant.character
    static let number = Swatch(light: 0xA37ACCFF, dark: 0xE6B450FF)            // constant.numeric, constant.language
    static let keyword = Swatch(light: 0xFA8532FF, dark: 0xFF8F40FF)           // keyword, storage
    static let `operator` = Swatch(light: 0xF2A191FF, dark: 0xF29668FF)        // keyword.operator, markup.inline.raw
    static let function = Swatch(light: 0xEBA400FF, dark: 0xFFB454FF)          // entity.name.function
    static let entity = Swatch(light: 0x22A4E6FF, dark: 0x59C2FFFF)            // entity.name
    static let tag = Swatch(light: 0x55B4D4FF, dark: 0x39BAE6FF)               // entity.name.tag, links
    static let member = Swatch(light: 0xF07171FF, dark: 0xF07178FF)            // variable.member
    static let decorator = Swatch(light: 0xE59645FF, dark: 0xE6C08AFF)         // meta.decorator

    // MARK: Terminal (terminal.ansi*)

    /// 16 entries: black, red, green, yellow, blue, magenta, cyan, white,
    /// then the bright ones.
    static let ansi: [Swatch] = [
        Swatch(light: 0x000000FF, dark: 0x1B1F29FF), Swatch(light: 0xF06B6CFF, dark: 0xF06B73FF),
        Swatch(light: 0x6CBF43FF, dark: 0x70BF56FF), Swatch(light: 0xE7A100FF, dark: 0xFDB04CFF),
        Swatch(light: 0x21A1E2FF, dark: 0x4FBFFFFF), Swatch(light: 0xA176CBFF, dark: 0xD0A1FFFF),
        Swatch(light: 0x4ABC96FF, dark: 0x93E2C8FF), Swatch(light: 0xC7C7C7FF, dark: 0xC7C7C7FF),
        Swatch(light: 0x686868FF, dark: 0x686868FF), Swatch(light: 0xF07171FF, dark: 0xF07178FF),
        Swatch(light: 0x86B300FF, dark: 0xAAD94CFF), Swatch(light: 0xEBA400FF, dark: 0xFFB454FF),
        Swatch(light: 0x22A4E6FF, dark: 0x59C2FFFF), Swatch(light: 0xA37ACCFF, dark: 0xD2A6FFFF),
        Swatch(light: 0x4CBF99FF, dark: 0x95E6CBFF), Swatch(light: 0xD1D1D1FF, dark: 0xFFFFFFFF),
    ]

    /// `0xRRGGBBAA` as an sRGB colour.
    static func rgba(_ value: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 24) & 0xFF) / 255, green: CGFloat((value >> 16) & 0xFF) / 255,
                blue: CGFloat((value >> 8) & 0xFF) / 255, alpha: CGFloat(value & 0xFF) / 255)
    }
}
