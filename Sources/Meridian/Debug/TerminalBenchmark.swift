import AppKit
import MeridianCore
import os

/// The Phase 05 terminal check: drives real terminal tabs in a project
/// window and writes what it found for the acceptance criteria.
///
/// Run with `Meridian --benchmark-terminal <out.json>`. For each installed
/// shell (zsh, bash, fish) it opens a tab, waits for the prompt, `cd`s into
/// a folder with a space and waits for the tab title to follow (OSC 7),
/// and has the shell write its environment to a file. Then it checks the
/// foreground-program detection, vim on the alternate screen, mouse
/// reporting, `runInteractive("aws --version")`, the stale-profile state
/// and the close guard, and quits.
@MainActor
enum TerminalBenchmark {
    private static let log = Logger(subsystem: "dev.meridian.app", category: "benchmark")

    static let argument = "--benchmark-terminal"

    static func run(output: URL, app: AppModel) {
        Task {
            var results: [String: Any] = [:]
            do {
                let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("meridian-terminal-fixture")
                try? FileManager.default.removeItem(at: root)
                try FileManager.default.createDirectory(at: root.appendingPathComponent("my dir"), withIntermediateDirectories: true)
                results.merge(await measure(root: root, app: app)) { $1 }
            } catch {
                results["error"] = error.localizedDescription
            }
            results["os"] = ProcessInfo.processInfo.operatingSystemVersionString
            do {
                let data = try JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys])
                try data.write(to: output)
            } catch {
                log.error("could not write benchmark results: \(error.localizedDescription, privacy: .public)")
            }
            NSApp.terminate(nil)
        }
    }

    private static func measure(root: URL, app: AppModel) async -> [String: Any] {
        var results: [String: Any] = [:]
        let ref = ProjectRef(path: root.path)
        app.open(path: root.path)
        guard let project = await FileTreeBenchmark.waitFor(seconds: 10, { app.existingProjectModel(for: ref) }) else {
            return ["error": "project window did not open"]
        }
        let terminal = project.terminal
        let savedShell = app.settings.terminalShell
        defer { app.settings.terminalShell = savedShell }
        try? await Task.sleep(for: .milliseconds(500))

        // Each shell: prompt, cd → title, environment.
        let shells = ["/bin/zsh", "/bin/bash", "/opt/homebrew/bin/fish", "/usr/local/bin/fish"]
            .filter { FileManager.default.isExecutableFile(atPath: $0) }
        var shellResults: [String: Any] = [:]
        for shell in shells {
            app.settings.terminalShell = shell
            let session = terminal.newShell()
            let name = (shell as NSString).lastPathComponent
            var report: [String: Any] = [:]
            let start = ContinuousClock.now
            // The first OSC 7 comes with the first prompt (precmd, PROMPT_COMMAND, fish_prompt).
            report["integrationReported"] = await waitFor(seconds: 15) { session.hasIntegration }
            report["promptMs"] = milliseconds(since: start)
            try? await Task.sleep(for: .milliseconds(300))
            type(session, "cd 'my dir'\r")
            let followed = await waitFor(seconds: 5) { session.title == "my dir" }
            report["titleFollowsCd"] = followed
            let envFile = root.appendingPathComponent("env-\(name).txt")
            let dump = name == "fish"
                ? "printf '%s\\n' $TERM_PROGRAM \"$AWS_PROFILE\" (status is-login; and echo login; or echo nologin) \"$PATH\" > \(envFile.path)\r"
                : "printf '%s\\n' \"$TERM_PROGRAM\" \"$AWS_PROFILE\" \"$([[ $- == *i* ]] && echo interactive)\" \"$PATH\" \"${ZDOTDIR:-unset}\" > \(envFile.path)\r"
            type(session, dump)
            let written = await waitFor(seconds: 5) { (try? String(contentsOf: envFile, encoding: .utf8))?.isEmpty == false }
            if written, let lines = try? String(contentsOf: envFile, encoding: .utf8).components(separatedBy: "\n") {
                report["termProgram"] = lines[0]
                report["interactiveOrLogin"] = lines.count > 2 ? lines[2] : ""
                report["pathHasHomebrew"] = lines.count > 3 && lines[3].contains("/opt/homebrew/bin")
                report["zdotdirRestored"] = lines.count > 4 ? !lines[4].contains("shell-integration") : true
            }
            shellResults[name] = report
        }
        results["shells"] = shellResults
        app.settings.terminalShell = savedShell

        guard let session = terminal.sessions.first else { return results }
        terminal.select(session)
        try? await Task.sleep(for: .milliseconds(300))

        // The foreground program shows in the title and counts as busy.
        type(session, "sleep 30\r")
        results["foregroundDetected"] = await waitFor(seconds: 4) { session.runningCommand == "sleep" && session.title == "sleep" }
        results["busyWhileRunning"] = !terminal.busySessions.isEmpty

        // Closing the window asks while it runs; Cancel keeps everything.
        if let window = project.window {
            window.performClose(nil)
            let sheet = await FileTreeBenchmark.waitFor(seconds: 2) { window.attachedSheet }
            results["closeAsksWhileBusy"] = sheet != nil
            if let sheet { window.endSheet(sheet, returnCode: .alertSecondButtonReturn) }
            try? await Task.sleep(for: .milliseconds(200))
            results["cancelKeepsProcess"] = window.isVisible && session.isRunning
        }
        type(session, "\u{03}")
        results["idleAfterInterrupt"] = await waitFor(seconds: 4) { session.runningCommand == nil }

        // vim takes the alternate screen and gives it back.
        type(session, "vim -u NONE -N\r")
        results["vimAlternateScreen"] = await waitFor(seconds: 5) { session.view.isAlternateScreen }
        type(session, "\u{1b}:q!\r")
        results["vimExitRestoresScreen"] = await waitFor(seconds: 5) { !session.view.isAlternateScreen }

        // A program asking for mouse reports (as htop and vim do) turns them on.
        type(session, "printf '\\033[?1000h'\r")
        results["mouseReportingOn"] = await waitFor(seconds: 3) { session.view.currentMouseMode != .off }
        type(session, "printf '\\033[?1000l'\r")
        _ = await waitFor(seconds: 3) { session.view.currentMouseMode == .off }

        // runInteractive.
        if FileManager.default.isExecutableFile(atPath: "/usr/local/bin/aws") || FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/aws") {
            let status = await terminal.runInteractive(["aws", "--version"])
            results["awsVersionStatus"] = Int(status)
            results["awsTabTitle"] = terminal.selected?.title ?? ""
            results["awsTabKeptOpen"] = terminal.selected?.exitStatus == 0
        }
        let failing = await terminal.runInteractive(["sh", "-c", "exit 3"])
        results["failingCommandStatus"] = Int(failing)

        // A profile change makes older tabs stale.
        let previous = project.state.awsProfile
        project.state.awsProfile = "meridian-benchmark"
        results["staleAfterProfileChange"] = session.startedProfile != project.executionContext.awsProfile
        project.state.awsProfile = previous

        // End everything, so quitting doesn't ask.
        terminal.shutdown()
        _ = await waitFor(seconds: 5) { terminal.sessions.allSatisfy { !$0.isRunning } }
        for session in terminal.sessions { terminal.close(session) }
        return results
    }

    private static func type(_ session: TerminalSession, _ text: String) {
        session.view.send(txt: text)
    }

    private static func waitFor(seconds: Double, _ check: @MainActor () -> Bool) async -> Bool {
        await FileTreeBenchmark.waitFor(seconds: seconds) { check() ? true : nil } ?? false
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        return (ms * 100).rounded() / 100
    }
}
