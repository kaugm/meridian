import AppKit
import MeridianCore
import MeridianEditor
import MeridianFormats

/// The Format menu's commands for JSON and YAML (Phase 08): Format
/// Document, Minify, Re-indent, Validate, and stepping through problems.
///
/// Formatting runs off the main actor (a 5 MB file takes a moment) and
/// lands as one undoable edit with the caret kept on its token or line. If
/// the text changed meanwhile, the result is dropped rather than applied
/// over newer typing. Text that doesn't parse isn't formatted: the alert
/// names the error and offers to show it.
extension EditorStore {
    enum FormatCommand {
        /// JSON pretty-printed, YAML re-indented, at the tab's indentation.
        case format
        /// JSON with no whitespace.
        case minify
        /// YAML re-indented.
        case reindent

        var title: String {
            switch self {
            case .format: "Format Document"
            case .minify: "Minify JSON"
            case .reindent: "Re-indent YAML"
            }
        }
    }

    /// A failure to format, with where to look.
    private struct FormatFailure: Error {
        let message: String
        let line: Int?
        let column: Int?
    }

    /// Whether `command` applies to the selected tab now.
    func canRun(_ command: FormatCommand) -> Bool {
        guard let buffer = selected, buffer.content == .text, !buffer.isInspecting else { return false }
        guard let format = buffer.dataFormat else {
            // OpenTofu files format through `tofu fmt` (Phase 11).
            return command == .format && toolFormatter(buffer) != nil
        }
        switch command {
        case .format: return true
        case .minify: return format == .json
        // Offered only for YAML that parses (ADR 0003).
        case .reindent: return format == .yaml && buffer.analysis?.hasErrors != true
        }
    }

    func run(_ command: FormatCommand) {
        if command == .format, let buffer = selected, buffer.dataFormat == nil, let formatter = toolFormatter(buffer) {
            runToolFormatter(formatter, on: buffer)
            return
        }
        guard canRun(command), let buffer = selected, let format = buffer.dataFormat,
              let view = buffer.editorView, let text = buffer.text else { return }
        let caret = view.textView.selectedRange().location
        let configuration = buffer.configuration
        let generation = buffer.generation
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Self.apply(command, format: format, to: text, caret: caret, configuration: configuration)
            }.value
            guard buffer.generation == generation, buffer.editorView === view else { return }
            switch result {
            case .success(let (formatted, newCaret)):
                guard formatted != text else { return }
                view.replaceAllText(with: formatted, caret: newCaret, actionName: command.title)
            case .failure(let failure):
                showFormatFailure(failure, command: command, buffer: buffer)
            }
        }
    }

    /// Format Document with an outside tool (`tofu fmt -`): the result
    /// replaces the text as one undoable edit unless the text changed
    /// meanwhile; a failure (a syntax error) is shown as tofu wrote it.
    private func runToolFormatter(_ formatter: @escaping (String) async throws -> String, on buffer: Buffer) {
        guard let view = buffer.editorView, let text = buffer.text else { return }
        let generation = buffer.generation
        let caret = view.textView.selectedRange().location
        Task {
            do {
                let formatted = try await formatter(text)
                guard buffer.generation == generation, buffer.editorView === view, formatted != text else { return }
                view.replaceAllText(with: formatted, caret: Self.offset(keepingLineOf: caret, from: text, in: formatted),
                                    actionName: FormatCommand.format.title)
            } catch let error as ExecError {
                showError("Couldn’t format “\(buffer.name)”.", detail: error.details.isEmpty ? error.summary : error.details)
            } catch {
                showError("Couldn’t format “\(buffer.name)”.", detail: error.localizedDescription)
            }
        }
    }

    /// The formatting itself, off the main actor.
    nonisolated private static func apply(_ command: FormatCommand, format: DataFormat, to text: String, caret: Int,
                                          configuration: EditorConfiguration) -> Result<(String, Int), FormatFailure> {
        switch (command, format) {
        case (.format, .json), (.minify, .json):
            let style: JSONFormatter.Style = command == .minify ? .minified : .pretty(indent: configuration.indentUnit)
            do throws(JSONIssue) {
                let result = try JSONFormatter.format(text, style: style, caret: caret)
                return .success((result.text, result.caret ?? 0))
            } catch {
                let position = JSONParser.diagnostics(for: text).first { $0.severity == .error }
                return .failure(FormatFailure(message: error.message, line: position?.line, column: position?.column))
            }
        case (.format, .yaml), (.reindent, .yaml):
            do throws(YAMLReindent.Failure) {
                let result = try YAMLReindent.reindent(text, width: configuration.tabWidth)
                return .success((result, YAMLReindent.mapOffset(caret, from: text, to: result)))
            } catch {
                var line: Int?
                var column: Int?
                if case .invalid = error, let first = YAMLValidator.analyze(text).diagnostics.first {
                    (line, column) = (first.line, first.column)
                }
                return .failure(FormatFailure(message: error.message, line: line, column: column))
            }
        default:
            return .failure(FormatFailure(message: "\(command.title) doesn’t apply to \(format.displayName).",
                                          line: nil, column: nil))
        }
    }

    private func showFormatFailure(_ failure: FormatFailure, command: FormatCommand, buffer: Buffer) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Couldn’t \(command == .minify ? "minify" : "format") “\(buffer.name)”."
        if let line = failure.line, let column = failure.column {
            alert.informativeText = "Line \(line), column \(column): \(failure.message)"
            alert.addButton(withTitle: "Show Error")
            alert.addButton(withTitle: "OK")
        } else {
            alert.informativeText = failure.message
        }
        let show = { (response: NSApplication.ModalResponse) in
            if failure.line != nil, response == .alertFirstButtonReturn,
               let line = failure.line, let column = failure.column {
                buffer.editorView?.goTo(line: line, column: column)
            }
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: show) } else { show(alert.runModal()) }
    }

    // MARK: Problems

    /// Go › Next Problem (Command-') and Previous Problem: the next problem
    /// after the caret in this file, whatever found it, wrapping around; in
    /// a file without any, the first problem of another open file, or of
    /// one the last `tofu validate` complained about.
    func goToProblem(_ step: Int, in problems: ProblemsStore, open: (String, Int, Int) -> Void) {
        guard let buffer = selected else { return }
        let list = problems.diagnostics(for: buffer.path)
        guard !list.isEmpty else {
            let others = problems.files.filter { $0.path != buffer.path }
            if let file = step > 0 ? others.first : others.last, let first = file.diagnostics.first {
                open(file.path, first.line, first.column)
            } else {
                NSSound.beep()
            }
            return
        }
        let here = (buffer.cursor.line, buffer.cursor.column)
        let target = step > 0
            ? list.first { ($0.line, $0.column) > here } ?? list.first
            : list.last { ($0.line, $0.column) < here } ?? list.last
        if let target { buffer.editorView?.goTo(line: target.line, column: target.column) }
    }
}
