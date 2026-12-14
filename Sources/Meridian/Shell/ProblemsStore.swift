import AppKit
import MeridianCore
import Observation

/// The errors and warnings found in the project's files, counted in the
/// status bar as VS Code does, and listed in its Problems popup.
///
/// Problems come from two places, kept apart so neither overwrites the
/// other: each open YAML or JSON buffer's live check (`.editor`, dropped
/// when its tab closes), and the last `tofu validate` of each root
/// (`.tofu`, Phase 11, kept until the next one, open or not). Counts are
/// kept up to date on every change so the status bar reads them for free.
@MainActor @Observable final class ProblemsStore {
    /// Where a file's problems came from.
    enum Origin: Hashable {
        case editor
        case tofu
    }

    /// The problems of one file, in `Diagnostic.ordered` order.
    struct FileProblems: Identifiable {
        let path: String
        let diagnostics: [Diagnostic]
        var id: String { path }
        var name: String { (path as NSString).lastPathComponent }
    }

    private(set) var errorCount = 0
    private(set) var warningCount = 0
    private var byPath: [String: [Origin: [Diagnostic]]] = [:]

    /// Where the Problems popup lines up: the status bar's counts. Menu
    /// commands (Validate) open it from there too.
    @ObservationIgnored let anchor = StatusMenuAnchor()

    /// Files with problems, in path order.
    var files: [FileProblems] {
        byPath.keys.sorted().map { FileProblems(path: $0, diagnostics: diagnostics(for: $0)) }
    }

    var isEmpty: Bool { byPath.isEmpty }

    /// A file's problems from every origin, in order.
    func diagnostics(for path: String) -> [Diagnostic] {
        guard let origins = byPath[path] else { return [] }
        return origins.count == 1 ? origins.values.first! : Diagnostic.ordered(Array(origins.values.joined()))
    }

    /// One origin's problems in a file.
    func diagnostics(for path: String, from origin: Origin) -> [Diagnostic] {
        byPath[path]?[origin] ?? []
    }

    /// Paths with problems from `origin`.
    func paths(from origin: Origin) -> [String] {
        byPath.compactMap { $0.value[origin] == nil ? nil : $0.key }
    }

    /// Replaces a file's problems from `origin` (an empty list removes them).
    func set(_ diagnostics: [Diagnostic], for path: String, from origin: Origin = .editor) {
        let ordered = Diagnostic.ordered(diagnostics)
        guard byPath[path]?[origin] ?? [] != ordered else { return }
        var origins = byPath[path] ?? [:]
        origins[origin] = ordered.isEmpty ? nil : ordered
        byPath[path] = origins.isEmpty ? nil : origins
        recount()
    }

    /// The file closed or stopped being checked: its editor problems go;
    /// tofu's stay until the next validate.
    func remove(_ path: String) {
        set([], for: path, from: .editor)
    }

    /// A file's tab followed a rename.
    func move(from old: String, to new: String) {
        guard let diagnostics = byPath.removeValue(forKey: old) else { return }
        byPath[new] = diagnostics
    }

    private func recount() {
        let all = byPath.values.flatMap { $0.values.joined() }
        errorCount = all.count { $0.severity == .error }
        warningCount = all.count { $0.severity == .warning }
    }

    // MARK: Presentation

    /// The colour of a problem in the gutter, its squiggle and the popup.
    static func color(for severity: Diagnostic.Severity) -> NSColor {
        severity == .error ? Ayu.error.color : Ayu.warning.color
    }
}
