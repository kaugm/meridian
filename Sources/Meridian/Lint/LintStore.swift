import Foundation
import MeridianCore
import MeridianLint
import MeridianSyntax
import os

/// Runs the installed linters on a window's open files and files what they
/// find as `.lint` problems (ADR 0031): underlined in the editor, counted
/// in the status bar, listed in the Problems popup.
///
/// Linters that read standard input check the live text when a file opens
/// and after typing pauses; TFLint, which reads its module from disk, checks
/// when a file opens or is saved. Only open files are linted: a project-wide
/// run would mean a linter process per file, and the user is looking at
/// these. A newer edit cancels a run still going, and a result for text that
/// has changed since is dropped, since its positions no longer fit.
@MainActor
final class LintStore {
    private static let log = Logger(subsystem: "dev.meridian.app", category: "lint")
    /// How long typing pauses before stdin linters run. Longer than the
    /// YAML/JSON check's 300 ms: each run starts a process.
    static let typingDelay: Duration = .milliseconds(600)
    /// Files longer than this (UTF-16 units, about bytes) aren't linted:
    /// yamllint took 31 s and 280 MB on a 5 MB file, past the 30 s timeout,
    /// so the run was all cost and no result (Phase 13).
    static let maximumLength = 1_048_576
    /// Above this, linting waits for open and save rather than following
    /// every pause in typing: a few seconds of linter per pause adds up.
    static let typingLength = 256 * 1024

    private let service = LintService()
    private let root: URL
    private let settings: AppSettings

    /// The window's execution context (ADR 0004).
    var context: () -> ExecutionContext = { ExecutionContext() }
    /// The open buffers, re-linted when a linter is turned on or off.
    var openBuffers: () -> [Buffer] = { [] }
    /// A file's linter problems changed (all linters merged, in order; an
    /// empty list clears them).
    var publish: (_ path: String, _ diagnostics: [Diagnostic]) -> Void = { _, _ in }

    /// Whether a buffer's tab is the one showing; set by `ProjectModel`.
    var isShowing: (Buffer) -> Bool = { _ in true }
    /// How long background tabs wait before their first check, and the
    /// gap between them.
    static let backgroundDelay: Duration = .seconds(3)
    static let backgroundSpacing: Duration = .milliseconds(400)
    /// Loaded tabs not yet checked because they weren't showing.
    private var waiting: [Buffer.ID: Buffer] = [:]
    private var waitingTask: Task<Void, Never>?

    /// Running or waiting runs, one per buffer and linter.
    private var tasks: [String: Task<Void, Never>] = [:]
    /// The latest problems of each file, by linter.
    private var results: [String: [String: [Diagnostic]]] = [:]
    /// The path each buffer's results are filed under, to clear them when
    /// its tab follows a rename.
    private var paths: [Buffer.ID: String] = [:]
    /// Failures already logged: a broken config would otherwise log on
    /// every pause in typing.
    private var loggedFailures: Set<String> = []
    /// Linters not found the last time one was wanted, for `coverage(of:)`.
    private var missing: Set<String> = []

    init(root: URL, settings: AppSettings) {
        self.root = root
        self.settings = settings
        observeSettings()
    }

    // MARK: Events

    /// The file opened, was reloaded from disk, or moved: every linter.
    /// A tab that isn't showing (restored at launch, or reloaded while
    /// another tab is selected) waits: it is checked when it is selected,
    /// or a few seconds later, one tab at a time, so reopening a window
    /// with many tabs starts one linter, not one per tab (Phase 13).
    func loaded(_ buffer: Buffer) {
        guard isShowing(buffer) else {
            waiting[buffer.id] = buffer
            scheduleWaiting()
            return
        }
        waiting[buffer.id] = nil
        lint(buffer, after: .zero, inputs: [.stdin, .savedFile])
    }

    /// A tab was selected: a waiting one is checked now.
    func selected(_ buffer: Buffer?) {
        guard let buffer, let waiting = waiting.removeValue(forKey: buffer.id) else { return }
        lint(waiting, after: .zero, inputs: [.stdin, .savedFile])
    }

    /// Checks the waiting tabs after a pause, spaced out so their linter
    /// processes don't all start at once.
    private func scheduleWaiting() {
        guard waitingTask == nil else { return }
        waitingTask = Task { [weak self] in
            try? await Task.sleep(for: Self.backgroundDelay)
            while !Task.isCancelled, let self, let id = self.waiting.keys.first,
                  let buffer = self.waiting.removeValue(forKey: id) {
                self.lint(buffer, after: .zero, inputs: [.stdin, .savedFile])
                try? await Task.sleep(for: Self.backgroundSpacing)
            }
            self?.waitingTask = nil
        }
    }

    /// The user typed: the linters that read the live text, once typing pauses.
    func edited(_ buffer: Buffer) {
        guard buffer.textLength <= Self.typingLength else { return }
        lint(buffer, after: Self.typingDelay, inputs: [.stdin])
    }

    /// The file was saved: the linters that read it from disk.
    func saved(_ buffer: Buffer) {
        lint(buffer, after: .zero, inputs: [.savedFile])
    }

    /// The tab closed: its runs stop and its problems go, as the YAML and
    /// JSON check's do.
    func closed(_ buffer: Buffer) {
        waiting[buffer.id] = nil
        for key in tasks.keys where key.hasPrefix(buffer.id.uuidString) {
            tasks.removeValue(forKey: key)?.cancel()
        }
        if let path = paths.removeValue(forKey: buffer.id) { clear(path) }
    }

    /// Stops every run and waiting check; the window is closing.
    func stop() {
        waitingTask?.cancel()
        waitingTask = nil
        waiting.removeAll()
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
    }

    // MARK: Running

    /// Starts (after `delay`) each enabled linter for the buffer's language
    /// whose input is in `inputs`.
    private func lint(_ buffer: Buffer, after delay: Duration, inputs: Set<Linter.Input>) {
        if let old = paths[buffer.id], old != buffer.path { clear(old) }
        guard buffer.content == .text, buffer.textLength <= Self.maximumLength,
              let language = Self.lintLanguage(of: buffer) else {
            // Renamed to plain text, or now too large: nothing to lint.
            closed(buffer)
            return
        }
        paths[buffer.id] = buffer.path
        let path = buffer.path
        let applicable = Linter.linters(for: language, fileName: buffer.name)
        // Linters for another language (after a rename) or turned off drop out.
        for id in results[path].map({ Array($0.keys) }) ?? []
        where !applicable.contains(where: { $0.id == id && settings.lints(with: $0.tool) }) {
            setResult(nil, for: id, path: path)
        }
        for linter in applicable where inputs.contains(linter.input) && settings.lints(with: linter.tool) {
            // A stand-in waits for the linter it replaces to give no
            // report (`runStandIn`), unless that one is turned off.
            if let replaced = linter.standsInFor, settings.lints(with: replaced) { continue }
            // A saved-file linter would read different text from disk.
            if linter.input == .savedFile, buffer.isDirty { continue }
            let key = "\(buffer.id.uuidString)/\(linter.id)"
            tasks[key]?.cancel()
            tasks[key] = Task { [weak self, weak buffer] in
                if delay > .zero { try? await Task.sleep(for: delay) }
                guard !Task.isCancelled, let self, let buffer else { return }
                await self.run(linter, on: buffer, path: path)
            }
        }
    }

    /// One run of one linter on the buffer's current text.
    private func run(_ linter: Linter, on buffer: Buffer, path: String) async {
        guard let text = buffer.text else { return }
        guard linter.accepts(text) else {
            setResult(nil, for: linter.id, path: path)
            return
        }
        let generation = buffer.generation
        guard let executable = await service.executable(for: linter, root: root) else {
            missing.insert(linter.id)
            setResult(nil, for: linter.id, path: path)
            await runStandIn(for: linter, on: buffer, path: path)
            return
        }
        missing.remove(linter.id)
        do throws(LintError) {
            let diagnostics = try await service.lint(linter, executable: executable, text: text, file: buffer.url,
                                                     root: root, context: context())
            guard !Task.isCancelled, buffer.generation == generation, buffer.path == path,
                  paths[buffer.id] == path else { return }
            loggedFailures.remove(linter.id)
            setResult(diagnostics, for: linter.id, path: path)
            if let standIn = standIn(for: linter, fileName: buffer.name) {
                setResult(nil, for: standIn.id, path: path)
            }
        } catch {
            switch error {
            case .cancelled:
                return
            case .failed(let tool, let detail):
                // A linter that can't run (no config, a missing plugin) shows
                // nothing rather than an error on every pause in typing.
                if loggedFailures.insert(linter.id).inserted {
                    Self.log.error("\(tool, privacy: .public) failed: \(detail, privacy: .public)")
                }
                setResult(nil, for: linter.id, path: path)
                await runStandIn(for: linter, on: buffer, path: path)
            }
        }
    }

    /// The linter that takes over when `linter` gives no report.
    private func standIn(for linter: Linter, fileName: String) -> Linter? {
        Linter.linters(for: linter.language, fileName: fileName).first { $0.standsInFor == linter.tool }
    }

    /// `linter` is missing or couldn't run: its stand-in checks the file
    /// instead, in the same task, so a newer edit cancels both.
    private func runStandIn(for linter: Linter, on buffer: Buffer, path: String) async {
        guard !Task.isCancelled, buffer.path == path, paths[buffer.id] == path,
              let standIn = standIn(for: linter, fileName: buffer.name), settings.lints(with: standIn.tool) else { return }
        await run(standIn, on: buffer, path: path)
    }

    // MARK: Results

    /// What checked a file without problems, for the Problems popup: zero
    /// problems means little when its linter isn't installed (ADR 0038).
    func coverage(of buffer: Buffer) -> String {
        let applicable = Self.lintLanguage(of: buffer).map { Linter.linters(for: $0, fileName: buffer.name) } ?? []
        let enabled = applicable.filter { settings.lints(with: $0.tool) }
        let checkers = (buffer.analysis == nil ? [] : ["Meridian"])
            + enabled.filter { results[buffer.path]?[$0.id] != nil }.map(\.source)
        if !checkers.isEmpty { return "checked by " + checkers.joined(separator: ", ") }
        if applicable.isEmpty { return "\(buffer.language.name) files aren’t checked" }
        if enabled.isEmpty { return "not checked: turned off in Settings › Tools" }
        if enabled.allSatisfy({ missing.contains($0.id) }) {
            return "not checked: \(enabled[0].source) isn’t installed"
        }
        return "not checked"
    }

    private func setResult(_ diagnostics: [Diagnostic]?, for linter: String, path: String) {
        var byLinter = results[path] ?? [:]
        guard byLinter[linter] != diagnostics else { return }
        byLinter[linter] = diagnostics
        results[path] = byLinter.isEmpty ? nil : byLinter
        publish(path, Diagnostic.ordered(Array(byLinter.values.joined())))
    }

    private func clear(_ path: String) {
        guard results.removeValue(forKey: path) != nil else { return }
        publish(path, [])
    }

    /// Settings › Tools turned a linter on or off: open files are checked
    /// again, which also clears a disabled linter's problems.
    private func observeSettings() {
        _ = withObservationTracking {
            settings.disabledLinters
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                for buffer in self.openBuffers() { self.loaded(buffer) }
                self.observeSettings()
            }
        }
    }

    /// The language a buffer is linted as. TypeScript isn't highlighted,
    /// but a project's ESLint may be set up for it.
    private static func lintLanguage(of buffer: Buffer) -> LintLanguage? {
        if let language = buffer.syntaxLanguage { return lintLanguage(language) }
        let isTypeScript = ["ts", "tsx", "mts", "cts"].contains(buffer.url.pathExtension.lowercased())
        return isTypeScript ? .javascript : nil
    }

    /// The linted language of a highlighted one. Scripts recognised by
    /// their `#!` line are linted too.
    private static func lintLanguage(_ language: SyntaxLanguage) -> LintLanguage? {
        switch language {
        case .python: .python
        case .javascript: .javascript
        case .yaml: .yaml
        case .swift: .swift
        case .hcl: .hcl
        case .bash: .shell
        case .json, .markdown, .dockerfile, .toml: nil
        }
    }
}
