import Foundation

/// Whether a root needs `tofu init` before tofu can read its state or
/// workspaces (Phase 10).
///
/// Two sources: a cheap look at the folder when the pane opens (no
/// `.terraform`, a provider in the lock file that isn't installed, a
/// module call that isn't), and tofu's own complaint when a command fails
/// anyway (a changed backend can't be seen from the files). Either way the
/// pane offers to run `tofu init` in a terminal tab, after asking.
public enum TofuInitStatus: Equatable, Sendable {
    case ready
    /// Why init is needed, in a sentence for the pane.
    case needed(String)

    public var reason: String? {
        if case .needed(let reason) = self { reason } else { nil }
    }

    /// Looks at `root`'s files. `scan` is its configuration, read before.
    public static func check(_ root: URL, scan: TofuFolderScan? = nil) -> TofuInitStatus {
        let scan = scan ?? TofuFolderScan.scan(root)
        let manager = FileManager.default
        let dataDirectory = root.appendingPathComponent(".terraform")
        let lockFile = root.appendingPathComponent(".terraform.lock.hcl")
        let lockText = try? String(contentsOf: lockFile, encoding: .utf8)
        var isDirectory: ObjCBool = false
        guard manager.fileExists(atPath: dataDirectory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            // A folder with nothing to install and no backend runs without init.
            if scan.hasBackend || scan.hasProvider || !scan.moduleCalls.isEmpty || lockText != nil {
                return .needed("This folder hasn’t been initialized (no .terraform folder).")
            }
            return .ready
        }
        if let lockText {
            let installed = dataDirectory.appendingPathComponent("providers")
            for provider in TofuLockFile.providers(in: lockText) {
                let folder = installed.appendingPathComponent(provider.source).appendingPathComponent(provider.version)
                if !manager.fileExists(atPath: folder.path) {
                    return .needed("Provider \(provider.source) \(provider.version) from the lock file isn’t installed.")
                }
            }
        }
        if !scan.moduleCalls.isEmpty {
            let installed = TofuModuleManifest.read(root).map { Set($0.keys) } ?? []
            if let missing = scan.moduleCalls.first(where: { !installed.contains($0) }) {
                return .needed("Module “\(missing)” isn’t installed.")
            }
        }
        return .ready
    }

    /// Recognizes tofu's own "run tofu init" errors in a failed command's
    /// output; nil for any other failure.
    public static func fromFailure(_ output: String) -> TofuInitStatus? {
        let text = TofuOutput.plain(output)
        let markers = [
            "Backend initialization required",
            "Backend configuration changed",
            "Inconsistent dependency lock file",
            "Required plugins are not installed",
            "Module not installed",
            "Missing required provider",
            "please run \"tofu init\"",
            "Please run \"tofu init\"",
        ]
        guard markers.contains(where: text.contains) else { return nil }
        let headline = text.split(separator: "\n")
            .first { $0.trimmingCharacters(in: .whitespaces).hasPrefix("Error:") }
            .map { $0.trimmingCharacters(in: .whitespaces).dropFirst("Error:".count).trimmingCharacters(in: .whitespaces) }
        return .needed(headline.map { $0.hasSuffix(".") ? $0 : $0 + "." } ?? "tofu asks for tofu init.")
    }
}

/// The providers pinned in `.terraform.lock.hcl`.
enum TofuLockFile {
    struct Provider: Equatable {
        /// `registry.opentofu.org/hashicorp/aws`, the path under `.terraform/providers`.
        let source: String
        let version: String
    }

    static func providers(in text: String) -> [Provider] {
        var providers: [Provider] = []
        var source: String?
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("provider "), let name = TofuFolderScan.firstLabel(line) {
                source = name
            } else if let current = source, line.hasPrefix("version"), let version = TofuFolderScan.stringValue(line) {
                providers.append(Provider(source: current, version: version))
                source = nil
            }
        }
        return providers
    }
}

/// `.terraform/modules/modules.json`: where `tofu init` put each module
/// call, keyed `net` or `net.subnets` for nested calls.
public enum TofuModuleManifest {
    private struct File: Decodable {
        struct Module: Decodable {
            let Key: String
            let Dir: String
        }
        let Modules: [Module]
    }

    /// Module keys to their folders (absolute), or nil without a manifest.
    public static func read(_ root: URL) -> [String: URL]? {
        let url = root.appendingPathComponent(".terraform/modules/modules.json")
        guard let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return nil }
        var modules: [String: URL] = [:]
        for module in file.Modules where !module.Key.isEmpty {
            let dir = module.Dir.hasPrefix("/") ? URL(fileURLWithPath: module.Dir)
                : root.appendingPathComponent(module.Dir)
            modules[module.Key] = dir.standardizedFileURL
        }
        return modules
    }
}

/// Cleaning up tofu's terminal output for display and matching.
public enum TofuOutput {
    /// Without ANSI colour codes and the box-drawing gutter tofu puts
    /// before diagnostics (`│ `, `╷`, `╵`).
    public static func plain(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        var iterator = text.unicodeScalars.makeIterator()
        while let scalar = iterator.next() {
            if scalar == "\u{1B}" {
                // CSI: ESC [ parameters final-byte
                guard let next = iterator.next() else { break }
                if next == "[" {
                    while let byte = iterator.next(), !(0x40...0x7E).contains(byte.value) {}
                }
                continue
            }
            result.unicodeScalars.append(scalar)
        }
        return result.split(separator: "\n", omittingEmptySubsequences: false).map { line -> Substring in
            var line = line
            if line.hasPrefix("│ ") { line = line.dropFirst(2) } else if line == "│" || line == "╷" || line == "╵" { line = "" }
            return line
        }.joined(separator: "\n")
    }
}
