/// The command-line tools Meridian drives, with what the UI needs to explain
/// one that is missing.
///
/// A feature whose tool cannot be found shows an empty state with the
/// install hint instead of an error, because "git isn't installed" is a
/// setup step, not a failure.
public struct Tool: Hashable, Identifiable, Sendable {
    /// The executable's name, looked up on the search path.
    public let name: String
    /// The name shown in the UI.
    public let displayName: String
    /// A one-line way to install it.
    public let installHint: String
    /// The arguments that print its version, used by Settings › Tools.
    public let versionArguments: [String]

    public var id: String { name }

    public static let git = Tool(
        name: "git",
        displayName: "Git",
        installHint: "Run xcode-select --install, or brew install git.",
        versionArguments: ["--version"]
    )
    public static let tofu = Tool(
        name: "tofu",
        displayName: "OpenTofu",
        installHint: "Run brew install opentofu.",
        versionArguments: ["version"]
    )
    public static let aws = Tool(
        name: "aws",
        displayName: "AWS CLI",
        installHint: "Run brew install awscli.",
        versionArguments: ["--version"]
    )

    // MARK: Linters

    // Optional (ADR 0031): a file is linted by whichever of these is
    // installed, and a missing one is skipped without a word.

    public static let ruff = Tool(
        name: "ruff",
        displayName: "Ruff (Python)",
        installHint: "Run brew install ruff.",
        versionArguments: ["--version"]
    )
    public static let eslint = Tool(
        name: "eslint",
        displayName: "ESLint (JavaScript)",
        installHint: "Run npm install --save-dev eslint in the project, or npm install -g eslint.",
        versionArguments: ["--version"]
    )
    public static let yamllint = Tool(
        name: "yamllint",
        displayName: "yamllint (YAML)",
        installHint: "Run brew install yamllint.",
        versionArguments: ["--version"]
    )
    public static let swiftlint = Tool(
        name: "swiftlint",
        displayName: "SwiftLint (Swift)",
        installHint: "Run brew install swiftlint.",
        versionArguments: ["version"]
    )
    public static let tflint = Tool(
        name: "tflint",
        displayName: "TFLint (OpenTofu)",
        installHint: "Run brew install tflint.",
        versionArguments: ["--version"]
    )

    // Syntax checks by the languages' own tools (ADR 0038), for what no
    // linter above reports. They only parse; none runs the file.

    public static let swiftc = Tool(
        name: "swiftc",
        displayName: "Swift compiler (Swift syntax)",
        installHint: "Run xcode-select --install.",
        versionArguments: ["--version"]
    )
    public static let node = Tool(
        name: "node",
        displayName: "Node.js (JavaScript syntax, without ESLint)",
        installHint: "Run brew install node.",
        versionArguments: ["--version"]
    )
    public static let bash = Tool(
        name: "bash",
        displayName: "Bash (shell syntax)",
        installHint: "macOS includes it at /bin/bash.",
        versionArguments: ["--version"]
    )

    /// The linters and syntax checks, in the order Settings › Tools lists them.
    public static let linters: [Tool] = [.ruff, .eslint, .yamllint, .swiftlint, .tflint, .swiftc, .node, .bash]

    /// Every tool, in the order Settings › Tools lists them.
    public static let all: [Tool] = [.git, .tofu, .aws] + linters
}
