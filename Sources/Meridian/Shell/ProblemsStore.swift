import AppKit
import MeridianCore
import Observation

/// The errors and warnings found in open files and by `tofu validate`.
/// The status bar counts the focused file's and its Problems popup lists
/// them (ADR 0038); Go › Next Problem also steps into the other files.
///
/// Problems come from three places, kept apart so none overwrites the
/// others: each open YAML or JSON buffer's live check (`.editor`, dropped
/// when its tab closes), the last `tofu validate` of each root (`.tofu`,
/// Phase 11, kept until the next one, open or not), and the linters'
/// reports on open files (`.lint`, ADR 0031, dropped when the tab closes).
@MainActor @Observable final class ProblemsStore {
    /// Where a file's problems came from.
    enum Origin: Hashable {
        case editor
        case tofu
        case lint
    }

    /// The problems of one file, in `Diagnostic.ordered` order.
    struct FileProblems: Identifiable {
        let path: String
        let diagnostics: [Diagnostic]
        var id: String { path }
        var name: String { (path as NSString).lastPathComponent }
    }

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

    /// How many errors and warnings a file has, from every origin.
    func counts(for path: String) -> (errors: Int, warnings: Int) {
        var counts = (errors: 0, warnings: 0)
        for diagnostic in (byPath[path] ?? [:]).values.joined() {
            if diagnostic.severity == .error { counts.errors += 1 } else { counts.warnings += 1 }
        }
        return counts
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

    // MARK: Presentation

    /// The colour of a problem in the gutter, its squiggle and the popup.
    static func color(for severity: Diagnostic.Severity) -> NSColor {
        severity == .error ? Ayu.error.color : Ayu.warning.color
    }
}
