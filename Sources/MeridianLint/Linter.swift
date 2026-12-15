import Foundation
import MeridianCore

/// One external linter: how to run it on a file and how to read its report
/// (ADR 0031).
///
/// Linters that read standard input check the buffer's live text, so they
/// run while the user types; TFLint reads a whole module from disk, so it
/// runs only when a file opens or is saved. Each one finds its own
/// configuration (`pyproject.toml`, `eslint.config.js`, `.yamllint`,
/// `.swiftlint.yml`, `.tflint.hcl`) from the directory it runs in.
public struct Linter: Hashable, Identifiable, Sendable {
    /// Where a linter reads the file from.
    public enum Input: Sendable {
        /// The live text, on standard input: runs while typing.
        case stdin
        /// The file on disk: runs on open and save, never on unsaved text.
        case savedFile
    }

    /// The report format, which picks the parser.
    enum Report: Sendable {
        case ruff, eslint, yamllint, swiftlint, tflint
    }

    public let tool: Tool
    public let language: LintLanguage
    public let input: Input
    /// Project-relative paths of a project-local install, tried before the
    /// search path: a project's own ESLint knows its plugins and config.
    public let localPaths: [String]
    let report: Report

    public var id: String { tool.name }
    /// What the Problems popup shows as a problem's source.
    public var source: String {
        switch report {
        case .ruff: "ruff"
        case .eslint: "ESLint"
        case .yamllint: "yamllint"
        case .swiftlint: "SwiftLint"
        case .tflint: "TFLint"
        }
    }

    // MARK: The linters

    public static let ruff = Linter(tool: .ruff, language: .python, input: .stdin,
                                    localPaths: [".venv/bin/ruff", "venv/bin/ruff"], report: .ruff)
    public static let eslint = Linter(tool: .eslint, language: .javascript, input: .stdin,
                                      localPaths: ["node_modules/.bin/eslint"], report: .eslint)
    public static let yamllint = Linter(tool: .yamllint, language: .yaml, input: .stdin,
                                        localPaths: [".venv/bin/yamllint", "venv/bin/yamllint"], report: .yamllint)
    public static let swiftlint = Linter(tool: .swiftlint, language: .swift, input: .stdin,
                                         localPaths: [], report: .swiftlint)
    public static let tflint = Linter(tool: .tflint, language: .hcl, input: .savedFile,
                                      localPaths: [], report: .tflint)

    public static let all: [Linter] = [.ruff, .eslint, .yamllint, .swiftlint, .tflint]

    /// The linters for a file in `language`. HCL is only linted in
    /// configuration files: TFLint checks modules, not `.tfvars` or other HCL.
    public static func linters(for language: LintLanguage, fileName: String) -> [Linter] {
        all.filter { linter in
            guard linter.language == language else { return false }
            if linter.report == .tflint {
                return ["tf", "tofu"].contains((fileName as NSString).pathExtension.lowercased())
            }
            return true
        }
    }

    // MARK: Running

    /// The arguments that lint `file`. Exit codes are not used to tell
    /// "found problems" from "failed" (each tool does that differently),
    /// so where a tool can, it is told to exit 0 when it finds problems.
    public func arguments(for file: URL) -> [String] {
        switch report {
        case .ruff:
            ["check", "--output-format", "json", "--exit-zero", "--force-exclude",
             "--stdin-filename", file.path, "-"]
        case .eslint:
            ["--format", "json", "--stdin", "--stdin-filename", file.path]
        case .yamllint:
            ["--format", "parsable", "-"]
        case .swiftlint:
            ["lint", "--use-stdin", "--reporter", "json", "--quiet"]
        case .tflint:
            ["--format=json", "--force"]
        }
    }

    /// Variables the linter needs besides the window's environment, given
    /// the active developer directory (`xcode-select -p`). SwiftLint loads
    /// SourceKit from Xcode's toolchain and crashes on a Mac with only the
    /// Command Line Tools unless `TOOLCHAIN_DIR` points at them; one the
    /// user set themselves is left alone.
    public func environment(developerDirectory: String?, inherited: [String: String]) -> [String: String] {
        guard report == .swiftlint, inherited["TOOLCHAIN_DIR"] == nil,
              let developerDirectory, developerDirectory.hasSuffix("CommandLineTools") else { return [:] }
        return ["TOOLCHAIN_DIR": developerDirectory]
    }

    /// Where to run it: the project root, where the configuration usually
    /// is (and ruff and ESLint look up from the file anyway); TFLint runs in
    /// the file's module.
    public func workingDirectory(for file: URL, root: URL) -> URL {
        report == .tflint ? file.deletingLastPathComponent() : root
    }

    // MARK: Reports

    /// Reads a run's output into problems in `file`, whose linted text was
    /// `text`. Throws when the output isn't a report: the tool failed (a
    /// broken config, a crash) rather than found problems.
    public func diagnostics(stdout: Data, stderr: String, text: String, file: URL) throws(LintError) -> [Diagnostic] {
        let positions = LintPositions(text)
        do {
            return switch report {
            case .ruff: try LintReports.ruff(stdout, positions, source: source)
            case .eslint: try LintReports.eslint(stdout, positions, source: source)
            case .yamllint: try LintReports.yamllint(stdout, positions, source: source)
            case .swiftlint: try LintReports.swiftlint(stdout, positions, source: source)
            case .tflint: try LintReports.tflint(stdout, positions, source: source, fileName: file.lastPathComponent)
            }
        } catch let error as LintError {
            throw error
        } catch {
            throw .failed(tool: tool.name, detail: LintError.summary(stderr: stderr, stdout: stdout))
        }
    }
}

/// Why a linter gave no report.
public enum LintError: Error, Equatable, Sendable {
    /// It ran but its output wasn't a report; `detail` is the first line
    /// of what it said, for the log.
    case failed(tool: String, detail: String)
    /// A newer edit or a closed tab stopped it.
    case cancelled

    /// The first non-empty line of stderr, or else of stdout.
    static func summary(stderr: String, stdout: Data) -> String {
        let candidates = [stderr, String(decoding: stdout.prefix(4096), as: UTF8.self)]
        for text in candidates {
            if let line = text.split(whereSeparator: \.isNewline).first(where: { !$0.allSatisfy(\.isWhitespace) }) {
                return String(line.prefix(300))
            }
        }
        return "no output"
    }
}
