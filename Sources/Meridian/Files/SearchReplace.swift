import AppKit
import MeridianCore
import os

/// Replace for the Power Menu's `/old => new` (ADR 0027, ADR 0041): every
/// match the search found, one file's, or one line's.
///
/// It lives on `ProjectModel` because it spans two stores: the search
/// (`FilesStore`) says what to change, and the editor (`EditorStore`) owns
/// files open in tabs. A file open in a tab is changed in the editor as
/// one undoable edit and left unsaved, so it can be checked and undone;
/// any other file is read, changed and written back by `TextFile`, keeping
/// its encoding, BOM and line endings, off the main actor. The menu asks
/// before replacing every match (`replaceQuestion`), since files on disk
/// can't be undone from here.
extension ProjectModel {
    nonisolated private static let replaceLog = Logger(subsystem: "dev.meridian.app", category: "replace")

    /// What a replace covers.
    enum ReplaceTarget: Equatable {
        /// Every file the search read.
        case all
        case file(String)
        /// One result row: every match on that line.
        case line(String, Int)
    }

    /// Whether there is anything to replace: a finished search with
    /// matches, for the text now typed, and no other replace under way.
    var canReplace: Bool {
        files.replacement != nil && files.lastTextSearch != nil && files.textResult?.files.isEmpty == false
            && !files.isSearchPending && !files.isSearchingText && !files.isReplacing
    }

    /// Replaces `target`'s matches.
    func replace(_ target: ReplaceTarget) {
        guard canReplace, let search = files.lastTextSearch, let replacement = files.replacement else { return }
        let template = search.query.template(for: replacement)
        files.replaceNotice = nil
        files.isReplacing = true
        switch target {
        case .all: performReplace(in: search.paths, line: nil, query: search.query, template: template)
        case .file(let path): performReplace(in: [path], line: nil, query: search.query, template: template)
        case .line(let path, let line): performReplace(in: [path], line: line, query: search.query, template: template)
        }
    }

    /// What the menu asks before replacing `target`: how much changes, and
    /// what can't be undone.
    func replaceQuestion(for target: ReplaceTarget) -> (title: String, detail: String) {
        guard let result = files.textResult else { return ("Replace?", "") }
        let verb = files.replacement?.isEmpty == true ? "Delete" : "Replace"
        let changed: [TextSearch.FileMatches]
        let title: String
        switch target {
        case .all:
            changed = result.files
            title = result.isTruncated ? "\(verb) every match in the project?"
                : "\(verb) on \(Self.count(result.matchCount, "line", "lines")) in \(Self.count(changed.count, "file", "files"))?"
        case .file(let path), .line(let path, _):
            changed = result.files.filter { $0.path == path }
            let name = (path as NSString).lastPathComponent
            if case .line(_, let line) = target { title = "\(verb) in \(name):\(line)?" } else { title = "\(verb) in \(name)?" }
        }
        let openCount = changed.count { editor.buffer(for: $0.path)?.content == .text }
        let writesFiles = result.isTruncated || changed.count > openCount
        return (title, writesFiles ? "Files not open in tabs can’t be undone." : "Open tabs change, unsaved.")
    }

    /// Changes open tabs here and the other files off the main actor, then
    /// searches again and reports what changed.
    private func performReplace(in paths: [String], line: Int?, query: TextSearch.Query, template: String) {
        guard let expression = try? query.expression() else { return }
        var matches = 0
        var changedFiles = 0
        var onDisk: [String] = []
        for path in paths {
            guard let buffer = editor.buffer(for: path) else {
                onDisk.append(path)
                continue
            }
            // A tab that isn't showing text (still loading, binary) is
            // left alone rather than written under it.
            guard buffer.content == .text, let view = buffer.editorView, let text = buffer.text else { continue }
            let result = TextSearch.replace(in: text, expression: expression, template: template, line: line)
            guard result.count > 0 else { continue }
            view.replaceAllText(with: result.text, caret: view.textView.selectedRange().location, actionName: "Replace")
            matches += result.count
            changedFiles += 1
        }
        let root = ref.url
        Task {
            let outcome = await Task.detached(priority: .userInitiated) {
                Self.replaceOnDisk(root: root, paths: onDisk, query: query, template: template, line: line)
            }.value
            matches += outcome.matches
            changedFiles += outcome.files
            files.replaceNotice = matches == 0 ? "Nothing replaced"
                : "Replaced \(Self.count(matches, "match", "matches")) in \(Self.count(changedFiles, "file", "files"))"
            files.rerunSearch()
            if !outcome.failures.isEmpty { showReplaceFailures(outcome.failures) }
        }
    }

    /// What a replace on disk did.
    private struct DiskOutcome: Sendable {
        var matches = 0
        var files = 0
        var failures: [(path: String, message: String)] = []
    }

    /// Reads, replaces and writes each file. Files the search skips (large
    /// or binary) are skipped here too; ones without a match aren't
    /// touched.
    nonisolated private static func replaceOnDisk(root: URL, paths: [String], query: TextSearch.Query,
                                                  template: String, line: Int?) -> DiskOutcome {
        var outcome = DiskOutcome()
        guard let expression = try? query.expression() else { return outcome }
        for path in paths {
            let url = root.appendingPathComponent(path)
            guard let data = TextSearch.readSearchable(url) else { continue }
            let contents = TextFile.decode(data)
            let result = TextSearch.replace(in: contents.text, expression: expression, template: template, line: line)
            guard result.count > 0 else { continue }
            do {
                try TextFile.write(result.text, format: contents.format, to: url)
                outcome.matches += result.count
                outcome.files += 1
            } catch {
                replaceLog.error("replace failed to write a file: \(error.localizedDescription, privacy: .public)")
                outcome.failures.append((path, error.localizedDescription))
            }
        }
        return outcome
    }

    private func showReplaceFailures(_ failures: [(path: String, message: String)]) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = failures.count == 1
            ? "“\(failures[0].path)” couldn’t be changed"
            : "\(failures.count) files couldn’t be changed"
        alert.informativeText = failures.prefix(5).map { "\($0.path): \($0.message)" }.joined(separator: "\n")
        if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }

    /// "1 match", "3 matches".
    private static func count(_ value: Int, _ one: String, _ many: String) -> String {
        "\(value.formatted()) \(value == 1 ? one : many)"
    }
}
