import Foundation

/// How a text file is stored on disk, so saving writes it back the same
/// way it was read: encoding, byte-order mark and line endings.
public struct TextFormat: Equatable, Hashable, Sendable {
    /// The encodings Meridian reads and writes.
    public enum Encoding: String, CaseIterable, Sendable {
        case utf8
        case utf16LittleEndian
        case utf16BigEndian
        /// The fallback for bytes that aren't valid UTF-8. A superset of
        /// Latin-1 that decodes every byte, so nothing is lost on a round trip.
        case windows1252

        /// The name in the status strip.
        public var displayName: String {
            switch self {
            case .utf8: "UTF-8"
            case .utf16LittleEndian: "UTF-16 LE"
            case .utf16BigEndian: "UTF-16 BE"
            case .windows1252: "Windows-1252"
            }
        }

        var foundation: String.Encoding {
            switch self {
            case .utf8: .utf8
            case .utf16LittleEndian: .utf16LittleEndian
            case .utf16BigEndian: .utf16BigEndian
            case .windows1252: .windowsCP1252
            }
        }

        var bom: [UInt8] {
            switch self {
            case .utf8: [0xEF, 0xBB, 0xBF]
            case .utf16LittleEndian: [0xFF, 0xFE]
            case .utf16BigEndian: [0xFE, 0xFF]
            case .windows1252: []
            }
        }
    }

    /// Line terminators. The editor always works with `\n`; the file's own
    /// style is restored on save.
    public enum LineEnding: String, CaseIterable, Sendable {
        case lf = "\n"
        case crlf = "\r\n"
        case cr = "\r"

        public var displayName: String {
            switch self {
            case .lf: "LF"
            case .crlf: "CRLF"
            case .cr: "CR"
            }
        }
    }

    public var encoding: Encoding
    /// Whether the file started with a byte-order mark (kept on save).
    public var hasBOM: Bool
    public var lineEnding: LineEnding

    public init(encoding: Encoding = .utf8, hasBOM: Bool = false, lineEnding: LineEnding = .lf) {
        self.encoding = encoding
        self.hasBOM = hasBOM
        self.lineEnding = lineEnding
    }

    /// The format of a new file.
    public static let `default` = TextFormat()
}

/// Reading and writing text files for the editor.
///
/// Reading detects the format (`TextFormat`) and normalizes line endings to
/// `\n`, so the editor, the gutter and every text tool only deal with one
/// terminator. Writing converts back and replaces the file atomically while
/// keeping its permissions (an executable script stays executable).
public enum TextFile {
    /// A file as read.
    public struct Contents: Equatable, Sendable {
        /// The text with `\n` line endings.
        public let text: String
        public let format: TextFormat
        /// The file had more than one line-ending style; saving makes it
        /// consistent (`format.lineEnding`, the most common one).
        public let hadMixedLineEndings: Bool
        /// Bytes on disk, to tell our own saves from outside changes.
        public let fingerprint: Fingerprint
    }

    /// Identifies file contents cheaply: size plus a hash of the bytes.
    public struct Fingerprint: Equatable, Hashable, Sendable {
        public let size: Int
        public let hash: Int

        public init(_ data: Data) {
            size = data.count
            var hasher = Hasher()
            hasher.combine(data)
            hash = hasher.finalize()
        }
    }

    /// Why a file can't be saved.
    public enum WriteError: Error, LocalizedError {
        /// The text has characters the file's encoding can't store.
        case notRepresentable(TextFormat.Encoding)

        public var errorDescription: String? {
            switch self {
            case .notRepresentable(let encoding):
                "The text contains characters that can’t be saved as \(encoding.displayName). Save it as UTF-8 instead."
            }
        }
    }

    // MARK: Opening

    /// What opening a file in the editor finds.
    public enum Loaded: Equatable, Sendable {
        case text(Contents)
        /// A NUL byte in the first 8000 bytes, the way git decides.
        case binary(fileSize: Int)
        /// Over `maximumSize`; the editor offers the default app instead.
        case tooLarge(fileSize: Int)
        case unreadable(String)
    }

    /// The largest file the editor opens. A text view holding more is no
    /// longer useful, and the memory adds up per tab.
    public static let maximumSize = 128 * 1_048_576
    /// From here on the editor uses large-file mode: no wrapping or
    /// current-line highlight, later no highlighting or live validation
    /// (ADR 0002).
    public static let largeFileThreshold = 8 * 1_048_576
    static let binarySniffLength = 8000

    /// Opens `url` for the editor.
    public static func load(_ url: URL) -> Loaded {
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            if size > maximumSize { return .tooLarge(fileSize: size) }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            return classify(data)
        } catch {
            return .unreadable(error.localizedDescription)
        }
    }

    /// Classifies bytes already read (separate from `load` for tests).
    static func classify(_ data: Data) -> Loaded {
        let sniff = data.prefix(binarySniffLength)
        // UTF-16 text is full of NULs; a BOM says it's text.
        let isUTF16 = sniff.starts(with: [0xFF, 0xFE]) || sniff.starts(with: [0xFE, 0xFF])
        if !isUTF16, sniff.contains(0) { return .binary(fileSize: data.count) }
        return .text(decode(data))
    }

    // MARK: Reading

    /// Reads and decodes `url`.
    public static func read(_ url: URL) throws -> Contents {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        return decode(data)
    }

    /// Decodes bytes: a BOM decides the encoding, then strict UTF-8, then
    /// Windows-1252 (which decodes any byte sequence).
    public static func decode(_ data: Data) -> Contents {
        let bytes = [UInt8](data.prefix(3))
        var encoding = TextFormat.Encoding.utf8
        var hasBOM = false
        for candidate in [TextFormat.Encoding.utf8, .utf16LittleEndian, .utf16BigEndian]
        where bytes.starts(with: candidate.bom) {
            encoding = candidate
            hasBOM = true
            break
        }
        let body = hasBOM ? data.dropFirst(encoding.bom.count) : data[...]
        let raw: String
        if hasBOM {
            raw = String(data: Data(body), encoding: encoding.foundation)
                ?? String(decoding: body, as: UTF8.self)
        } else if let utf8 = String(validating: body, as: UTF8.self) {
            raw = utf8
        } else {
            encoding = .windows1252
            raw = String(data: Data(body), encoding: .windowsCP1252) ?? String(decoding: body, as: UTF8.self)
        }
        let (text, ending, mixed) = normalizeLineEndings(raw)
        return Contents(
            text: text,
            format: TextFormat(encoding: encoding, hasBOM: hasBOM, lineEnding: ending),
            hadMixedLineEndings: mixed,
            fingerprint: Fingerprint(data)
        )
    }

    /// Converts every line ending to `\n` and reports the most common style
    /// (LF when there are none) and whether styles were mixed.
    static func normalizeLineEndings(_ text: String) -> (String, TextFormat.LineEnding, Bool) {
        var lf = 0, crlf = 0, cr = 0
        var scan = text
        scan.withUTF8 { utf8 in
            var index = 0
            while index < utf8.count {
                switch utf8[index] {
                case 0x0D:
                    if index + 1 < utf8.count && utf8[index + 1] == 0x0A {
                        crlf += 1
                        index += 1
                    } else {
                        cr += 1
                    }
                case 0x0A:
                    lf += 1
                default:
                    break
                }
                index += 1
            }
        }
        let styles = [lf, crlf, cr].filter { $0 > 0 }.count
        let ending: TextFormat.LineEnding
        if crlf > lf && crlf >= cr { ending = .crlf } else if cr > lf && cr > crlf { ending = .cr } else { ending = .lf }
        guard crlf > 0 || cr > 0 else { return (text, .lf, false) }
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return (normalized, ending, styles > 1)
    }

    // MARK: Writing

    /// Encodes `text` (with `\n` endings) in `format`.
    public static func encode(_ text: String, format: TextFormat) throws -> Data {
        let converted = format.lineEnding == .lf ? text : text.replacingOccurrences(of: "\n", with: format.lineEnding.rawValue)
        guard let body = converted.data(using: format.encoding.foundation, allowLossyConversion: false) else {
            throw WriteError.notRepresentable(format.encoding)
        }
        // Foundation adds a BOM for UTF-16 by default only for `.utf16`; the
        // explicit-endian encodings don't, so the BOM is ours to add.
        return format.hasBOM ? Data(format.encoding.bom) + body : body
    }

    /// Writes `text` to `url` atomically and returns the new fingerprint.
    ///
    /// The bytes go to a temporary file in the same volume, which then
    /// replaces the original with `replaceItemAt`, keeping the original's
    /// permissions and extended attributes. A symlink is followed, so the
    /// link stays a link and its target gets the new contents.
    @discardableResult
    public static func write(_ text: String, format: TextFormat, to url: URL) throws -> Fingerprint {
        let data = try encode(text, format: format)
        let target = url.resolvingSymlinksInPath()
        let manager = FileManager.default
        guard manager.fileExists(atPath: target.path) else {
            try data.write(to: target, options: .atomic)
            return Fingerprint(data)
        }
        let scratch = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                      appropriateFor: target, create: true)
        defer { try? manager.removeItem(at: scratch) }
        let temporary = scratch.appendingPathComponent(target.lastPathComponent)
        try data.write(to: temporary)
        _ = try manager.replaceItemAt(target, withItemAt: temporary)
        return Fingerprint(data)
    }

    /// The fingerprint of what is on disk now, or nil if it can't be read.
    public static func fingerprint(of url: URL) -> Fingerprint? {
        (try? Data(contentsOf: url, options: .mappedIfSafe)).map(Fingerprint.init)
    }
}

/// The few language facts Phase 03 needs: a name for the status strip and
/// the line-comment token for Toggle Comment. Phase 04's registry
/// (tree-sitter grammars) replaces this.
public struct Language: Equatable, Sendable {
    public let name: String
    /// Nil when the language has no line comments (JSON, plain text).
    public let lineComment: String?

    public init(name: String, lineComment: String?) {
        self.name = name
        self.lineComment = lineComment
    }

    public static let plainText = Language(name: "Plain Text", lineComment: nil)

    /// Detects the language from a file name.
    public static func detect(fileName: String) -> Language {
        let lower = fileName.lowercased()
        if lower == "dockerfile" || lower.hasPrefix("dockerfile.") || lower.hasSuffix(".dockerfile") {
            return Language(name: "Dockerfile", lineComment: "#")
        }
        if lower == "makefile" { return Language(name: "Makefile", lineComment: "#") }
        switch (lower as NSString).pathExtension {
        case "yaml", "yml": return Language(name: "YAML", lineComment: "#")
        case "json": return Language(name: "JSON", lineComment: nil)
        case "tf", "tofu", "tfvars", "hcl": return Language(name: "HCL", lineComment: "#")
        case "toml": return Language(name: "TOML", lineComment: "#")
        case "sh", "bash", "zsh": return Language(name: "Shell", lineComment: "#")
        case "py", "pyi", "pyw": return Language(name: "Python", lineComment: "#")
        case "swift": return Language(name: "Swift", lineComment: "//")
        case "js", "mjs", "cjs", "jsx": return Language(name: "JavaScript", lineComment: "//")
        case "md", "markdown": return Language(name: "Markdown", lineComment: nil)
        case "go", "ts", "tsx", "java", "kt", "c", "h", "cpp", "rs":
            return Language(name: (lower as NSString).pathExtension.uppercased(), lineComment: "//")
        case "sql": return Language(name: "SQL", lineComment: "--")
        case "ini", "cfg", "conf": return Language(name: "Config", lineComment: "#")
        default: break
        }
        if lower.hasPrefix(".") && (lower.hasSuffix("rc") || lower.hasSuffix("ignore") || lower == ".env" || lower.hasPrefix(".env.")) {
            return Language(name: "Config", lineComment: "#")
        }
        return .plainText
    }
}
