import Foundation

/// Reads the colour codes in a command's output (SGR escape sequences), so
/// a streamed `tofu plan` shows in its own colours: green `+`, red `-`,
/// bold addresses (Phase 11).
///
/// Only what plain command-line tools write is understood: reset, bold,
/// dim, italic, underline and the 8/16/256 colours. Other escape sequences
/// (cursor moves, window titles) are dropped, never shown as text. The
/// style carries from one line to the next, as in a terminal, so callers
/// keep a `Style` per stream.
public enum ANSIText {
    /// How a run of text is drawn.
    public struct Style: Equatable, Sendable {
        /// A palette index: 0–7 normal, 8–15 bright, 16–255 the 256-colour
        /// cube; nil is the default colour.
        public var foreground: Int?
        public var bold = false
        public var dim = false
        public var italic = false
        public var underline = false

        public init(foreground: Int? = nil, bold: Bool = false, dim: Bool = false,
                    italic: Bool = false, underline: Bool = false) {
            self.foreground = foreground
            self.bold = bold
            self.dim = dim
            self.italic = italic
            self.underline = underline
        }

        /// The terminal's default: no colour, no emphasis.
        public static let plain = Style()
    }

    /// A stretch of text in one style.
    public struct Run: Equatable, Sendable {
        public var text: String
        public var style: Style

        public init(_ text: String, _ style: Style = .plain) {
            self.text = text
            self.style = style
        }
    }

    /// Splits `line` into styled runs, starting from `style` and leaving
    /// it as the line ends. Empty runs are left out.
    public static func parse(_ line: String, style: inout Style) -> [Run] {
        var runs: [Run] = []
        var text = ""
        let scalars = Array(line.unicodeScalars)
        var index = 0

        func flush() {
            guard !text.isEmpty else { return }
            if let last = runs.last, last.style == style {
                runs[runs.count - 1].text += text
            } else {
                runs.append(Run(text, style))
            }
            text = ""
        }

        while index < scalars.count {
            let scalar = scalars[index]
            guard scalar == "\u{1B}" else {
                text.unicodeScalars.append(scalar)
                index += 1
                continue
            }
            // ESC [ params final: a control sequence (CSI).
            if index + 1 < scalars.count, scalars[index + 1] == "[" {
                var end = index + 2
                while end < scalars.count, !(0x40...0x7E).contains(scalars[end].value) { end += 1 }
                guard end < scalars.count else { break }
                if scalars[end] == "m" {
                    flush()
                    let parameters = String(String.UnicodeScalarView(scalars[(index + 2)..<end]))
                    apply(parameters, to: &style)
                }
                index = end + 1
            } else if index + 1 < scalars.count, scalars[index + 1] == "]" {
                // ESC ] … BEL or ESC \: an operating system command (title).
                var end = index + 2
                while end < scalars.count, scalars[end] != "\u{07}",
                      !(scalars[end] == "\u{1B}" && end + 1 < scalars.count && scalars[end + 1] == "\\") {
                    end += 1
                }
                index = end < scalars.count && scalars[end] == "\u{1B}" ? end + 2 : end + 1
            } else {
                // A two-byte escape (ESC 7, ESC =): skip both.
                index += 2
            }
        }
        flush()
        return runs
    }

    /// `line` without any escape sequences.
    public static func strip(_ line: String) -> String {
        guard line.contains("\u{1B}") else { return line }
        var style = Style.plain
        return parse(line, style: &style).map(\.text).joined()
    }

    /// Applies one SGR sequence's parameters (`1;31`, `0`, `38;5;208`).
    static func apply(_ parameters: String, to style: inout Style) {
        let codes = parameters.isEmpty ? [0] : parameters.split(separator: ";", omittingEmptySubsequences: false)
            .map { Int($0) ?? 0 }
        var index = 0
        while index < codes.count {
            let code = codes[index]
            switch code {
            case 0: style = .plain
            case 1: style.bold = true
            case 2: style.dim = true
            case 3: style.italic = true
            case 4: style.underline = true
            case 22: style.bold = false; style.dim = false
            case 23: style.italic = false
            case 24: style.underline = false
            case 30...37: style.foreground = code - 30
            case 39: style.foreground = nil
            case 90...97: style.foreground = code - 90 + 8
            case 38:
                // 38;5;n (palette) or 38;2;r;g;b (true colour, which has no
                // palette index and keeps the default colour).
                if index + 2 < codes.count, codes[index + 1] == 5 {
                    style.foreground = min(max(codes[index + 2], 0), 255)
                    index += 2
                } else if index + 4 < codes.count, codes[index + 1] == 2 {
                    index += 4
                }
            default: break
            }
            index += 1
        }
    }
}
