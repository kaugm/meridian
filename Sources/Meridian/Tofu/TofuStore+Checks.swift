import AppKit
import MeridianCore
import MeridianGit
import MeridianTofu
import Observation

/// What a root's last `tofu validate` found, for the OpenTofu pane.
struct TofuValidationSummary: Equatable {
    let errors: Int
    let warnings: Int
    let date: Date

    var text: String {
        if errors == 0 && warnings == 0 { return "Valid" }
        var parts: [String] = []
        if errors > 0 { parts.append("\(errors) \(errors == 1 ? "error" : "errors")") }
        if warnings > 0 { parts.append("\(warnings) \(warnings == 1 ? "warning" : "warnings")") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Validate and fmt

/// `tofu validate` and `tofu fmt` for a root (Phase 11, ADR 0029).
///
/// Validate's diagnostics go through the same pipeline as YAML and JSON
/// problems (ADR 0026): `validated` hands them to `ProjectModel`, which
/// files them in `ProblemsStore` under the `.tofu` origin and marks open
/// buffers. Fmt is previewed first (`tofu fmt -check -diff`) in the diff
/// view, and only applied after an alert whose default is Cancel.
extension TofuStore {
    /// Runs `tofu validate -json` in `root`. With `showsResult`, the
    /// Problems popup opens when it finishes (Validate from a menu);
    /// validate on save stays quiet. A failure that isn't a validation
    /// result (init needed, tofu missing) shows in the pane.
    func validate(_ root: TofuRoot, showsResult: Bool = true) {
        guard !validating.contains(root.path) else { return }
        validating.insert(root.path)
        let context = context(for: root)
        Task {
            defer { validating.remove(root.path) }
            do throws(ExecError) {
                let validation = try await service.validate(in: root.url, context: context)
                let byFile = await Task.detached(priority: .userInitiated) {
                    Self.diagnostics(of: validation, root: root.url)
                }.value
                validations[root.path] = TofuValidationSummary(errors: validation.errorCount,
                                                               warnings: validation.warningCount, date: .now)
                validated(root, byFile)
                if showsResult { showProblems() }
            } catch {
                if case .cancelled = error { return }
                if let needed = TofuInitStatus.fromFailure(error.details) {
                    update(root) { $0.initStatus = needed }
                } else {
                    lastError = error
                }
                if showsResult { showPane() }
            }
        }
    }

    /// The diagnostics by file, with columns in UTF-16 units read from the
    /// files on disk (what tofu read). Off the main actor.
    nonisolated static func diagnostics(of validation: TofuValidation, root: URL) -> [URL: [Diagnostic]] {
        var lines: [URL: [Substring]] = [:]
        let fallback = (try? FileManager.default.contentsOfDirectory(atPath: root.path))?
            .filter { $0.hasSuffix(".tf") || $0.hasSuffix(".tofu") }
            .sorted()
            .first
            .map { root.appendingPathComponent($0) }
        return validation.diagnostics(root: root, fallback: fallback) { url, line in
            if lines[url] == nil {
                let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                lines[url] = text.split(separator: "\n", omittingEmptySubsequences: false)
            }
            guard let fileLines = lines[url], line >= 1, line <= fileLines.count else { return nil }
            return String(fileLines[line - 1])
        }
    }

    /// Validate for a file: its root's validation. A root that needs
    /// `tofu init` can't validate; when the user asked, the pane shows why.
    func validate(file: URL, showsResult: Bool) {
        guard let root = root(containing: file) else { return }
        guard status(of: root).initStatus == .ready else {
            if showsResult {
                select(root)
                showPane()
            }
            return
        }
        validate(root, showsResult: showsResult)
    }

    // MARK: Fmt

    /// Format…: `tofu fmt -check -diff -recursive` in `root`, shown in the
    /// editor area as a diff per file, with Apply Formatting.
    func previewFormatting(_ root: TofuRoot) {
        let preview = TofuFmtPreview(root: root)
        showsDetail()
        closeDetail()
        showsPlan = false
        fmtPreview = preview
        refresh(preview)
    }

    /// Runs the check again for `preview`.
    func refresh(_ preview: TofuFmtPreview) {
        preview.isLoading = true
        let context = context(for: preview.root)
        Task {
            do throws(ExecError) {
                preview.show(try await service.fmtCheck(in: preview.root.url, context: context))
            } catch {
                preview.error = error
            }
            preview.isLoading = false
        }
    }

    func closeFmtPreview() {
        fmtPreview = nil
    }

    /// Apply Formatting: asks (Cancel is the default, ARCHITECTURE §3),
    /// saves unsaved changes to the files first so formatting doesn't
    /// start a conflict, runs `tofu fmt -recursive`, reloads the open
    /// buffers and checks again.
    func confirmFormatting(_ preview: TofuFmtPreview) {
        let files = preview.files.map { preview.root.url.appendingPathComponent($0.path) }
        guard !files.isEmpty else { return }
        let unsaved = unsavedFiles(files)
        let alert = NSAlert()
        alert.messageText = files.count == 1
            ? "Format “\(preview.files[0].path)” with tofu fmt?"
            : "Format \(files.count) files in \(preview.root.displayName) with tofu fmt?"
        alert.informativeText = "This runs tofu fmt -recursive, which rewrites the files as the preview shows."
            + (unsaved.isEmpty ? "" : " Unsaved changes to \(unsaved.joined(separator: ", ")) are saved first.")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: unsaved.isEmpty ? "Format Files" : "Save and Format")
        present(alert) { [weak self] response in
            guard let self, response == .alertSecondButtonReturn else { return }
            guard unsaved.isEmpty || self.saveFiles(files) else { return }
            Task { await self.applyFormatting(preview, files: files) }
        }
    }

    private func applyFormatting(_ preview: TofuFmtPreview, files: [URL]) async {
        preview.isLoading = true
        do throws(ExecError) {
            try await service.fmt(in: preview.root.url, context: context(for: preview.root))
            reloadFiles(files)
            preview.formattedCount = files.count
        } catch {
            preview.error = error
        }
        refresh(preview)
    }
}

// MARK: - Fmt preview model

/// The fmt preview in the editor area: the files `tofu fmt` would change
/// and, for the chosen one, the change as a diff.
@MainActor @Observable final class TofuFmtPreview: Identifiable {
    let id = UUID()
    let root: TofuRoot
    private(set) var files: [TofuFmtCheck.File] = []
    /// The diff of the chosen file, parsed for `DiffTextRepresentable`.
    private(set) var diff: GitDiff.File?
    var selectedPath: String? {
        didSet { if selectedPath != oldValue { updateDiff() } }
    }
    var isLoading = true
    var error: ExecError?
    /// How many files the last Apply Formatting rewrote.
    var formattedCount: Int?
    /// Bumped to step to the next or previous change.
    private(set) var stepRequest: (id: Int, direction: Int) = (0, 0)

    init(root: TofuRoot) {
        self.root = root
    }

    func show(_ check: TofuFmtCheck) {
        files = check.files
        error = nil
        if selectedPath == nil || !files.contains(where: { $0.path == selectedPath }) {
            selectedPath = files.first?.path
        }
        updateDiff()
    }

    func step(_ direction: Int) {
        stepRequest = (stepRequest.id + 1, direction)
    }

    private func updateDiff() {
        guard let file = files.first(where: { $0.path == selectedPath }) else {
            diff = nil
            return
        }
        diff = GitDiff.parse(file.diff).files.first
    }
}
