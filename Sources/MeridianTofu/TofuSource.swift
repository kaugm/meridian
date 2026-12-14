import Foundation

/// Finds the `resource` or `data` block that declares a state resource,
/// for the inspector's link to the source (Phase 10).
///
/// The module path is followed through `.terraform/modules/modules.json`
/// when `tofu init` wrote one (it knows registry and git modules too), or
/// through local `source = "./…"` paths otherwise. Then the module's
/// configuration files are searched for the block's header line.
public enum TofuSourceLocator {
    public struct Location: Equatable, Sendable {
        public let file: URL
        /// 1-based.
        public let line: Int
    }

    /// Where `address` is declared under `root`, or nil (a module that
    /// isn't installed or isn't local, a block written unusually).
    public static func locate(_ address: TofuAddress, root: URL) -> Location? {
        guard let folder = moduleFolder(TofuAddress.moduleNames(address.module), root: root) else { return nil }
        let keyword = address.mode == .data ? "data" : "resource"
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { TofuRootFinder.isConfiguration($0.lastPathComponent) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for file in files {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            if let line = line(declaring: keyword, address.type, address.name, in: text) {
                return Location(file: file, line: line)
            }
        }
        return nil
    }

    /// The 1-based line of `resource "type" "name"` in `text`.
    static func line(declaring keyword: String, _ type: String, _ name: String, in text: String) -> Int? {
        var number = 0
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            number += 1
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix(keyword) else { continue }
            let labels = quoted(line)
            if labels.count >= 2, labels[0] == type, labels[1] == name,
               line.dropFirst(keyword.count).first.map({ $0 == " " || $0 == "\"" }) == true {
                return number
            }
        }
        return nil
    }

    /// The quoted strings of a block header, in order.
    private static func quoted(_ line: String) -> [String] {
        var labels: [String] = []
        var current: String?
        for character in line {
            if character == "\"" {
                if let label = current { labels.append(label); current = nil } else { current = "" }
            } else if current != nil {
                current?.append(character)
            } else if character == "{" {
                break
            }
        }
        return labels
    }

    /// The folder of the module reached by `names` from `root`.
    static func moduleFolder(_ names: [String], root: URL) -> URL? {
        if names.isEmpty { return root }
        if let manifest = TofuModuleManifest.read(root), let folder = manifest[names.joined(separator: ".")] {
            return folder
        }
        var folder = root
        for name in names {
            var source: URL?
            let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                .filter { TofuRootFinder.isConfiguration($0.lastPathComponent) }
            for file in files {
                guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
                source = localSource(ofModule: name, in: text, folder: folder)
                if source != nil { break }
            }
            guard let next = source else { return nil }
            folder = next
        }
        return folder
    }

    /// The local `source` of `module "name"` in `text`.
    static func localSource(ofModule name: String, in text: String, folder: URL) -> URL? {
        var inBlock = false
        var depth = 0
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if depth == 0, line.hasPrefix("module"), TofuFolderScan.firstLabel(line) == name {
                inBlock = true
            } else if inBlock, depth == 1, line.hasPrefix("source"), let value = TofuFolderScan.stringValue(line) {
                guard value.hasPrefix("./") || value.hasPrefix("../") else { return nil }
                return folder.appendingPathComponent(value).standardizedFileURL
            }
            depth += TofuFolderScan.braceBalance(line)
            if depth <= 0 {
                depth = 0
                inBlock = false
            }
        }
        return nil
    }
}

/// An SF Symbol name for a resource type, so the tree can be scanned by
/// shape: storage, network, compute, identity and so on. Matched on words
/// in the type, provider-agnostic (`aws_s3_bucket`, `google_storage_bucket`).
public enum TofuResourceSymbol {
    /// Checked in order: the more specific types (`security_group`,
    /// `target_group`) before the words they contain (`group`).
    private static let table: [(words: [String], symbol: String)] = [
        (["security_group", "firewall", "waf", "acl", "shield"], "shield"),
        (["lb", "alb", "elb", "load_balancer", "listener", "target_group"], "arrow.triangle.branch"),
        (["iam", "role", "policy", "user", "group", "identity", "service_account"], "person.badge.key"),
        (["kms", "secret", "key", "certificate", "acm", "ssm"], "key"),
        (["s3", "bucket", "storage", "efs", "ebs", "volume", "disk"], "archivebox"),
        (["vpc", "subnet", "route", "gateway", "network", "nat", "eip", "peering", "endpoint", "eni"], "network"),
        (["dns", "route53", "zone", "record", "cloudfront", "cdn"], "globe"),
        (["db", "rds", "dynamodb", "database", "sql", "elasticache", "redis", "table"], "cylinder"),
        (["lambda", "function"], "function"),
        (["instance", "launch", "autoscaling", "ecs", "eks", "cluster", "container", "kubernetes", "node"], "server.rack"),
        (["sqs", "sns", "queue", "topic", "eventbridge", "event", "kinesis", "pubsub"], "tray.2"),
        (["log", "cloudwatch", "alarm", "metric", "monitor", "dashboard"], "chart.xyaxis.line"),
    ]

    public static func symbol(for type: String) -> String {
        let words = Set(type.split(separator: "_").map(String.init).dropFirst())
        let name = type.split(separator: "_").dropFirst().joined(separator: "_")
        for entry in table {
            for word in entry.words where word.contains("_") ? name.contains(word) : words.contains(word) {
                return entry.symbol
            }
        }
        return "cube"
    }
}
