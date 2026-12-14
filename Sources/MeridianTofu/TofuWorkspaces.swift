import Foundation

/// A root's workspaces, as `tofu workspace list` reports them (ADR 0004).
///
/// Two workspaces matter in a window. The folder's *selected* one is what
/// `tofu workspace select` wrote to `.terraform/environment`, which every
/// shell in the folder uses. The *viewed* one is Meridian's alone: it is
/// set as `TF_WORKSPACE` for the window's own tofu commands and leaves the
/// folder untouched. Listing and selecting always run without
/// `TF_WORKSPACE`, since tofu reports (and refuses to change) the
/// overridden workspace otherwise.
public struct TofuWorkspaces: Equatable, Sendable {
    public static let defaultName = "default"

    /// In tofu's order (alphabetical, `default` first).
    public var names: [String]
    /// The folder's selected workspace.
    public var selected: String

    public init(names: [String], selected: String) {
        self.names = names
        self.selected = selected
    }

    /// Parses `tofu workspace list`: one name a line, the selected one
    /// after `* `. Notes tofu adds (about `TF_WORKSPACE`) are skipped.
    public static func parse(_ output: String) -> TofuWorkspaces {
        var names: [String] = []
        var selected = defaultName
        for rawLine in TofuOutput.plain(output).split(separator: "\n") {
            var line = Substring(rawLine)
            var isSelected = false
            if line.hasPrefix("* ") {
                isSelected = true
                line = line.dropFirst(2)
            } else if line.hasPrefix("  ") {
                line = line.dropFirst(2)
            } else {
                continue
            }
            let name = line.trimmingCharacters(in: .whitespaces)
            guard isValidName(name) else { continue }
            names.append(name)
            if isSelected { selected = name }
        }
        if names.isEmpty { names = [defaultName] }
        return TofuWorkspaces(names: names, selected: selected)
    }

    /// The folder's selected workspace from `.terraform/environment`,
    /// without running tofu: what the status bar shows before the pane has
    /// listed workspaces. `default` when the file is absent.
    public static func selected(in root: URL) -> String {
        let url = root.appendingPathComponent(".terraform/environment")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return defaultName }
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? defaultName : name
    }

    /// Whether tofu would accept `name` for a new workspace: letters,
    /// digits, `-`, `_` and `.`, as a path component (tofu stores
    /// workspaces under `terraform.tfstate.d/<name>` and in backend keys).
    public static func isValidName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 90, name != ".", name != "..", !name.hasPrefix(".") else { return false }
        return name.unicodeScalars.allSatisfy { scalar in
            CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII || "-_.".unicodeScalars.contains(scalar)
        }
    }

    /// Why `name` can't be a new workspace, or nil when it can.
    public func problem(withNewName name: String) -> String? {
        if name.isEmpty { return nil }
        if !Self.isValidName(name) { return "Use letters, digits, “-”, “_” and “.”." }
        if names.contains(name) { return "A workspace named “\(name)” already exists." }
        return nil
    }
}
