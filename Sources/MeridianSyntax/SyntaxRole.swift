/// What a stretch of code is, for colouring. The highlight queries name
/// their captures after these cases (`@keyword`, `@string`, ...); the app
/// maps each role to a colour, so the library never deals in colours.
public enum SyntaxRole: String, CaseIterable, Sendable {
    case keyword
    case string
    case number
    /// `true`, `false`, `null`, command-line flags, constant-looking names.
    case constant
    /// Mapping keys: YAML and JSON keys, HCL and TOML attribute names.
    case property
    /// HCL block labels, TOML table names, YAML tags, Dockerfile images.
    case type
    case function
    case comment
    /// Shell and HCL interpolations, Dockerfile variables.
    case variable
    /// YAML anchors and aliases.
    case label
    case escape
    /// Markdown headings.
    case heading
    /// Markdown link destinations and labels.
    case link
    /// Markdown code blocks.
    case literal

    /// The role for a query capture name; only the first dotted component
    /// counts, so `@string.special` is a string.
    public init?(captureName: String) {
        let first = captureName.split(separator: ".", maxSplits: 1).first.map(String.init) ?? captureName
        self.init(rawValue: first)
    }
}
