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

    init(root: URL, settings: AppSettings) {
        self.root = root
        self.settings = settings
        observeSettings()
    }

    // MARK: Events

    /// The file opened, was reloaded from disk, or moved: every linter.
    func loaded(_ buffer: Buffer) {
        lint(buffer, after: .zero, inputs: [.stdin, .savedFile])
    }

    /// The user typed: the linters that read the live text, once typing pauses.
    func edited(_ buffer: Buffer) {
        lint(buffer, after: Self.typingDelay, inputs: [.stdin])
    }

    /// The file was saved: the linters that read it from disk.
    func saved(_ buffer: Buffer) {
        lint(buffer, after: .zero, inputs: [.savedFile])
    }

    /// The tab closed: its runs stop and its problems go, as the YAML and
    /// JSON check's do.
    func closed(_ buffer: Buffer) {
        for key in tasks.keys where key.hasPrefix(buffer.id.uuidString) {
            tasks.removeValue(forKey: key)?.cancel()
        }
        if let path = paths.removeValue(forKey: buffer.id) { clear(path) }
    }

    // MARK: Running

    /// Starts (after `delay`) each enabled linter for the buffer's language
    /// whose input is in `inputs`.
    private func lint(_ buffer: Buffer, after delay: Duration, inputs: Set<Linter.Input>) {
        if let old = paths[buffer.id], old != buffer.path { clear(old) }
        guard buffer.content == .text, let language = buffer.syntaxLanguage.flatMap(Self.lintLanguage) else {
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
        let generation = buffer.generation
        guard let executable = await service.executable(for: linter, root: root) else {
            setResult(nil, for: linter.id, path: path)
            return
        }
        do throws(LintError) {
            let diagnostics = try await service.lint(linter, executable: executable, text: text, file: buffer.url,
                                                     root: root, context: context())
            guard !Task.isCancelled, buffer.generation == generation, buffer.path == path,
                  paths[buffer.id] == path else { return }
            loggedFailures.remove(linter.id)
            setResult(diagnostics, for: linter.id, path: path)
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
            }
        }
    }

    // MARK: Results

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

    /// The linted language of a highlighted one. Scripts recognised by
    /// their `#!` line are linted too.
    static func lintLanguage(_ language: SyntaxLanguage) -> LintLanguage? {
        switch language {
        case .python: .python
        case .javascript: .javascript
        case .yaml: .yaml
        case .swift: .swift
        case .hcl: .hcl
        case .json, .bash, .markdown, .dockerfile, .toml: nil
        }
    }
}
