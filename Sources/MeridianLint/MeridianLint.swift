/// Namespace for the MeridianLint library: external linters (ruff, ESLint,
/// yamllint, SwiftLint, TFLint) and syntax checks (swiftc, Node, bash) run through `Exec`, their reports turned
/// into Core's `Diagnostic` so the editor underlines them like any other
/// problem (ADR 0031, ADR 0038).
public enum MeridianLint {
    /// The module's name, which the stub test checks so the target is linked and tested.
    public static let moduleName = "MeridianLint"
}

/// The languages a linter can check. The app maps its highlighting
/// language onto this (feature libraries can't see each other,
/// ARCHITECTURE §2), so a script recognised by its `#!` line is linted too.
public enum LintLanguage: String, CaseIterable, Sendable {
    case python
    case javascript
    case yaml
    case swift
    case hcl
    case shell
}
