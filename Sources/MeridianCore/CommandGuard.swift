import Foundation

/// The commands Meridian refuses to run, whoever asks (REQUIREMENTS,
/// OpenTofu: "Plan, never apply").
///
/// `Exec` checks every command against it before launching anything, and
/// the terminal's `runInteractive` does the same for the commands it types
/// on the app's behalf, so no feature can apply infrastructure changes by
/// accident or by a later change: the hand-off is *Copy apply command*,
/// which the user runs themselves (ADR 0029). A test calls `Exec` with
/// `tofu apply` and checks that nothing ran.
public enum CommandGuard {
    /// The infrastructure tools whose changing subcommands are refused.
    /// Terraform is listed although Meridian only runs tofu, so a
    /// Settings › Tools path pointing at terraform is caught too.
    static let infrastructureTools: Set<String> = ["tofu", "terraform"]
    /// Subcommands that change infrastructure: `apply`, and `destroy`,
    /// which is `apply -destroy`.
    static let refusedSubcommands: Set<String> = ["apply", "destroy"]

    /// Why `tool` with `arguments` may not run, or nil when it may.
    /// `tool` is a name or a path; the subcommand is the first argument
    /// that isn't a global option (`tofu -chdir=envs/prod apply`).
    public static func refusal(tool: String, arguments: [String]) -> String? {
        let name = (tool as NSString).lastPathComponent
        guard infrastructureTools.contains(name),
              let subcommand = arguments.first(where: { !$0.hasPrefix("-") }),
              refusedSubcommands.contains(subcommand) else { return nil }
        return "Meridian never runs \(name) \(subcommand). Copy the apply command from the plan view "
            + "and run it in a terminal yourself."
    }

    /// `refusal` for a whole command line, tool first (`["tofu", "apply"]`).
    public static func refusal(command: [String]) -> String? {
        guard let tool = command.first else { return nil }
        return refusal(tool: tool, arguments: Array(command.dropFirst()))
    }
}
