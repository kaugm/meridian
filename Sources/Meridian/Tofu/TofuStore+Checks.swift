import AppKit
import MeridianCore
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

/// A root's last `tofu fmt`, for the OpenTofu pane.
struct TofuFormatSummary: Equatable {
    /// How many files tofu rewrote; none when all were formatted already.
    let fileCount: Int
    let date: Date

    var help: String {
        let files = switch fileCount {
        case 0: "every file was already formatted"
        case 1: "1 file rewritten"
        default: "\(fileCount) files rewritten"
        }
        return "tofu fmt, \(date.formatted(.relative(presentation: .named))): \(files)"
    }
}

// MARK: - Validate and fmt

/// `tofu validate` and `tofu fmt` for a root (Phase 11, ADR 0029).
///
/// Validate's diagnostics go through the same pipeline as YAML and JSON
/// problems (ADR 0026): `validated` hands them to `ProjectModel`, which
/// files them in `ProblemsStore` under the `.tofu` origin and marks open
/// buffers. Fmt runs at once and reports in the same line of the pane
/// (ADR 0046).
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

    /// Format: `tofu fmt -recursive` in `root`, reported as validate is:
    /// a check mark and "Formatted" in the pane. tofu formats what is on
    /// disk, so unsaved changes to the root's files are saved first, and
    /// the open buffers of the files it rewrote are read again. A failure
    /// (a syntax error, tofu missing) shows in the pane.
    func format(_ root: TofuRoot) {
        guard !formatting.contains(root.path), saveUnsavedFiles(root) else { return }
        showPane()
        formatting.insert(root.path)
        formatted[root.path] = nil
        lastError = nil
        let context = context(for: root)
        Task {
            defer { formatting.remove(root.path) }
            do throws(ExecError) {
                let paths = try await service.fmt(in: root.url, context: context)
                reloadFiles(paths.map { root.url.appendingPathComponent($0) })
                formatted[root.path] = TofuFormatSummary(fileCount: paths.count, date: .now)
            } catch {
                if case .cancelled = error { return }
                lastError = error
            }
        }
    }
}
