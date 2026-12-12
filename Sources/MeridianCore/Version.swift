/// Meridian's version, shared by the app, `mrd --version` and `build-app.sh`
/// (which reads `string` out of this file for `Info.plist`), so there is one
/// place to bump it.
public enum MeridianVersion {
    /// The marketing version, `MAJOR.MINOR.PATCH`.
    public static let string = "0.1.0"
    /// The bundle identifier, used by `mrd` to find the app through LaunchServices.
    public static let bundleIdentifier = "dev.meridian.app"
}
