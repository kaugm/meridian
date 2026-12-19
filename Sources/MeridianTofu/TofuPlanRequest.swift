import Foundation

/// The options of one plan run, from the Plan popup, and the `tofu plan`
/// arguments they make (Phase 11).
///
/// The plan always goes to a file (`-out`), so the view, Save Plan… and
/// the apply command the user copies all describe exactly what was
/// planned, and never asks for input (`-input=false`): a missing variable
/// is an error to read, not a prompt nobody can answer.
public struct TofuPlanRequest: Hashable, Sendable {
    /// `-refresh-only`: only reconcile the state with real objects.
    public var refreshOnly = false
    /// `-destroy`: plan to destroy everything the workspace tracks.
    public var destroy = false
    /// `-target` addresses, one per entry.
    public var targets: [String] = []
    /// `-var-file` paths, relative to the root.
    public var varFiles: [String] = []

    public init(refreshOnly: Bool = false, destroy: Bool = false, targets: [String] = [], varFiles: [String] = []) {
        self.refreshOnly = refreshOnly
        self.destroy = destroy
        self.targets = targets
        self.varFiles = varFiles
    }

    /// Why the request can't run, or nil.
    public var problem: String? {
        if refreshOnly && destroy { return "A plan can’t be both refresh-only and destroy." }
        if let bad = cleanTargets.first(where: { $0.contains(" ") && !$0.contains("[") }) {
            return "“\(bad)” isn’t a resource address."
        }
        return nil
    }

    /// Targets without blank lines or surrounding spaces.
    public var cleanTargets: [String] {
        targets.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// `plan -input=false -out=<file>` and the options. Never `-no-color`:
    /// the output view shows tofu's colours.
    public func arguments(planFile: URL) -> [String] {
        var arguments = ["plan", "-input=false", "-out=" + planFile.path]
        if refreshOnly { arguments.append("-refresh-only") }
        if destroy { arguments.append("-destroy") }
        arguments += cleanTargets.map { "-target=" + $0 }
        arguments += varFiles.map { "-var-file=" + $0 }
        return arguments
    }

    /// The options in a few words, for the view's header: "destroy,
    /// 2 targets, prod.tfvars".
    public var description: String {
        var parts: [String] = []
        if refreshOnly { parts.append("refresh-only") }
        if destroy { parts.append("destroy all") }
        let targets = cleanTargets
        if targets.count == 1 { parts.append("target \(targets[0])") }
        if targets.count > 1 { parts.append("\(targets.count) targets") }
        parts += varFiles.map { ($0 as NSString).lastPathComponent }
        return parts.joined(separator: ", ")
    }
}

/// A variable definitions file in a root module, offered as a `-var-file`.
public struct TofuVarFile: Hashable, Identifiable, Sendable {
    /// Relative to the root: `prod.tfvars`, `env/prod.tfvars`.
    public let path: String
    /// tofu loads it by itself (`terraform.tfvars`, `*.auto.tfvars`), so
    /// passing it again would only repeat it.
    public let isAutomatic: Bool

    public var id: String { path }

    /// The `.tfvars` and `.tfvars.json` files in `root` and its direct
    /// subfolders (not `.terraform` or other hidden folders), automatic
    /// ones first, then by path.
    public static func find(in root: URL) -> [TofuVarFile] {
        let manager = FileManager.default
        var found: [TofuVarFile] = []
        func scan(_ folder: URL, prefix: String) {
            guard let names = try? manager.contentsOfDirectory(atPath: folder.path) else { return }
            for name in names where !name.hasPrefix(".") {
                let url = folder.appendingPathComponent(name)
                var isDirectory: ObjCBool = false
                guard manager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
                if isDirectory.boolValue {
                    if prefix.isEmpty { scan(url, prefix: name + "/") }
                } else if isVarFile(name) {
                    found.append(TofuVarFile(path: prefix + name, isAutomatic: prefix.isEmpty && isAutomatic(name)))
                }
            }
        }
        scan(root, prefix: "")
        return found.sorted { lhs, rhs in
            lhs.isAutomatic != rhs.isAutomatic ? lhs.isAutomatic
                : lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending
        }
    }

    static func isVarFile(_ name: String) -> Bool {
        name.hasSuffix(".tfvars") || name.hasSuffix(".tfvars.json")
    }

    static func isAutomatic(_ name: String) -> Bool {
        name == "terraform.tfvars" || name == "terraform.tfvars.json"
            || name.hasSuffix(".auto.tfvars") || name.hasSuffix(".auto.tfvars.json")
    }
}
