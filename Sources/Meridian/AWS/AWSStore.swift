import Foundation
import MeridianAWS
import MeridianCore
import Observation

/// The window's view of the AWS profiles it can switch to: the names in
/// `~/.aws/config` and `~/.aws/credentials`, read again each time the
/// OpenTofu pane's profile menu opens so a profile added in a shell shows
/// up without a restart. Choosing one is `ProjectModel.selectAWSProfile`,
/// which puts it in the window's `ExecutionContext` (ADR 0004).
///
/// Identity, SSO expiry and re-login (Phase 09) are not here yet.
@MainActor @Observable final class AWSStore {
    /// The profiles found, `default` first.
    private(set) var profiles: [AWSProfile] = []

    /// Reads the profile files off the main actor (they are small, but on
    /// a network home folder a read may stall).
    func loadProfiles() async {
        profiles = await Task.detached(priority: .userInitiated) { AWSProfiles.load() }.value
    }

    /// The profile Meridian's commands use when the window hasn't chosen
    /// one: `AWS_PROFILE` in the app's own environment, else the AWS CLI's
    /// `default`.
    nonisolated static var environmentProfile: String {
        ProcessInfo.processInfo.environment["AWS_PROFILE"].flatMap { $0.isEmpty ? nil : $0 }
            ?? AWSProfiles.defaultName
    }

    /// Names (never values) of credential variables in the app's own
    /// environment. They win over the default profile, so the switcher
    /// warns about them until a profile is chosen (which strips them).
    nonisolated static var environmentCredentialNames: [String] {
        ExecutionContext.credentialVariableNames(in: ProcessInfo.processInfo.environment.keys)
    }
}
