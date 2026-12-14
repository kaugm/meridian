import AppKit
import MeridianCore
import os

/// Replace for the title bar's Text search (ADR 0027): every match the
/// search found, one file's, or one line's, with the replace row's text.
///
/// It lives on `ProjectModel` because it spans two stores: the search
/// (`FilesStore`) says what to change, and the editor (`EditorStore`) owns
/// files open in tabs. A file open in a tab is changed in the editor as
/// one undoable edit and left unsaved, so it can be checked and undone;
/// any other file is read, changed and written back by `TextFile`, keeping
/// its encoding, BOM and line endings, off the main actor. Replacing every
/// match asks first, since files on disk can't be undone from here.
extension ProjectModel {
    nonisolated private static let replaceLog = Logger(subsystem: "dev.meridian.app", category: "replace")

    /// What a replace covers.
    enum ReplaceTarget {
        /// Every file the search read (Replace All, Return in the row).
        case all
        /// A file's header in the results.
        case file(String)
        /// One result row: every match on that line.
        case line(String, Int)
    }

    /// Whether there is anything to replace: the row is open over a
    /// finished search with matches.
    var canReplace: Bool {
        files.showsReplace && files.lastTextSearch != nil && files.textResult?.files.isEmpty == false
    }

    /// Replaces `target`'s matches, asking first for `.all`.
    func replace(_ target: ReplaceTarget) {
        guard canReplace, let search = files.lastTextSearch else { return }
        let template = search.query.template(for: files.replacement)
        switch target {
        case .all:
            confirmReplaceAll(search.query) { [weak self] in
                self?.performReplace(in: search.paths, line: nil, query: search.query, template: template)
            }
        case .file(let path):
            performReplace(in: [path], line: nil, query: search.query, template: template)
        case .line(let path, let line):
            performReplace(in: [path], line: line, query: search.query, template: template)
        }
    }

    /// The Replace All question: how many matches in how many files, what
    /// becomes what, and which files can't be undone.
    private func confirmReplaceAll(_ query: TextSearch.Query, then perform: @escaping () -> Void) {
        guard let result = files.textResult else { return }
        let fileCount = result.files.count
        let openCount = result.files.count { editor.buffer(for: $0.path)?.content == .text }
        let alert = NSAlert()
        alert.messageText = result.isTruncated
            ? "Replace all matches in the project?"
            : "Replace \(Self.count(result.matchCount, "match", "matches")) in \(Self.count(fileCount, "file", "files"))?"
        let becomes = files.replacement.isEmpty ? "is deleted" : "becomes “\(files.replacement)”"
        var detail = "“\(query.text)” \(becomes)."
        if result.isTruncated {
            detail += " The list shows the first \(result.matchCount.formatted()); every match is replaced."
        }
        if openCount > 0 {
            detail += " Files open in tabs change in the editor and stay unsaved."
        }
        if result.isTruncated || fileCount > openCount {
            detail += " Other files are written now, and Undo can’t take that back."
        }
        alert.informativeText = detail
        alert.addButton(withTitle: "Replace")
        alert.addButton(withTitle: "Cancel")
        if let window {
            alert.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { perform() } }
        } else if alert.runModal() == .alertFirstButtonReturn {
            perform()
        }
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
