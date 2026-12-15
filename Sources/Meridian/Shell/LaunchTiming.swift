import MeridianCore
import os

/// Logs how long after the process started each launch milestone was
/// reached, once per launch: the first project window on screen, then its
/// file tree's first row (the window is usable). `docs/PERFORMANCE.md`
/// reads these lines from the unified log to check the launch budget
/// (ARCHITECTURE §5); they also show up as signpost events in Instruments.
@MainActor
enum LaunchTiming {
    private static let log = Logger(subsystem: "dev.meridian.app", category: "launch")
    private static let signposter = OSSignposter(subsystem: "dev.meridian.app", category: "launch")
    private static var reached: Set<String> = []

    /// Records `milestone` the first time it is reached in this process.
    static func mark(_ milestone: String) {
        guard reached.insert(milestone).inserted, let elapsed = ProcessStart.milliseconds() else { return }
        signposter.emitEvent("launch", "\(milestone, privacy: .public)")
        log.notice("launch: \(milestone, privacy: .public) after \(elapsed, privacy: .public) ms")
    }
}
