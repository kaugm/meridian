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

    /// Every tool, in the order Settings › Tools lists them.
    public static let all: [Tool] = [.git, .tofu, .aws]
}
