import Foundation
import MeridianCore
import Testing
@testable import MeridianTofu

/// Where tofu is installed, if it is.
let installedTofu: String? = ["/opt/homebrew/bin/tofu", "/usr/local/bin/tofu"]
    .first { FileManager.default.isExecutableFile(atPath: $0) }

/// Runs the real `tofu` (when installed) through `TofuService` on a small
/// root of `terraform_data` resources, which needs no provider downloads:
/// validate's diagnostics, that the fmt preview is exactly what `tofu fmt`
/// then writes, and a plan streamed to a file and read back as JSON.
@Suite(.enabled(if: installedTofu != nil, "tofu is not installed"))
struct TofuServiceIntegrationTests {
    let exec = Exec(baseEnvironment: ["HOME": NSHomeDirectory()],
                    loginShellPATH: { "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin" })

    private func makeRoot(_ files: [String: String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tofu-it-\(UUID().uuidString)")
        for (path, text) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        return root
    }

    /// Applies a fmt diff's hunks to `old`, as the preview shows them.
    private func applyPreview(_ diff: String, to old: String) -> String {
        var lines = old.components(separatedBy: "\n")
        var offset = 0
        var index = 0
        let diffLines = diff.components(separatedBy: "\n")
        var i = 0
        while i < diffLines.count {
            let line = diffLines[i]
            if line.hasPrefix("@@") {
                let start = Int(line.split(separator: " ")[1].dropFirst().split(separator: ",")[0])!
                index = start - 1 + offset
            } else if line.hasPrefix("-"), !line.hasPrefix("---") {
                lines.remove(at: index)
                offset -= 1
            } else if line.hasPrefix("+"), !line.hasPrefix("+++") {
                lines.insert(String(line.dropFirst()), at: index)
                index += 1
                offset += 1
            } else if line.hasPrefix(" ") {
                index += 1
            }
            i += 1
        }
        return lines.joined(separator: "\n")
    }

    @Test func fmtPreviewMatchesWhatFmtWrites() async throws {
        let root = try makeRoot([
            "main.tf": "variable \"env\" {\ndefault = \"dev\"\n}\nresource \"terraform_data\" \"a\" {\n  input=var.env\n}\n",
            "modules/net/main.tf": "variable \"x\" {\n  type=string\n}\n",
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        let service = TofuService(exec: exec)
        let check = try await service.fmtCheck(in: root, context: ExecutionContext())
        #expect(check.files.map(\.path).sorted() == ["main.tf", "modules/net/main.tf"])
        var predicted: [String: String] = [:]
        for file in check.files {
            let old = try String(contentsOf: root.appendingPathComponent(file.path), encoding: .utf8)
            predicted[file.path] = applyPreview(file.diff, to: old)
        }
        try await service.fmt(in: root, context: ExecutionContext())
        for (path, text) in predicted {
            #expect(try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) == text)
        }
        #expect(try await service.fmtCheck(in: root, context: ExecutionContext()).isFormatted)

        let formatted = try await service.fmt(text: "locals {\nfoo=\"bar\"\n}\n", in: root, context: ExecutionContext())
        #expect(formatted == "locals {\n  foo = \"bar\"\n}\n")
    }

    @Test func validatesAndPlans() async throws {
        let root = try makeRoot([
            "main.tf": """
            variable "secret" {
              type      = string
              sensitive = true
              default   = "s3cret"
            }
            resource "terraform_data" "a" {
              input = { name = "web", ports = [80] }
            }
            resource "terraform_data" "b" {
              input = var.secret
            }
            output "id" {
              value = terraform_data.a.id
            }

            """,
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        let service = TofuService(exec: exec)
        _ = try await exec.run("tofu", ["init", "-input=false", "-no-color"], in: root,
                               options: ExecOptions(timeout: .seconds(120)))

        let valid = try await service.validate(in: root, context: ExecutionContext())
        #expect(valid.isValid && valid.entries.isEmpty)

        // A reference to an undeclared resource: an error at its place.
        let main = root.appendingPathComponent("main.tf")
        let good = try String(contentsOf: main, encoding: .utf8)
        try Data((good + "resource \"terraform_data\" \"c\" {\n  input = nope.x\n}\n").utf8).write(to: main)
        let invalid = try await service.validate(in: root, context: ExecutionContext())
        #expect(!invalid.isValid && invalid.errorCount >= 1)
        let byFile = invalid.diagnostics(root: root, fallback: main) { _, _ in nil }
        #expect(byFile[main.standardizedFileURL]?.first?.line == 16)
        try Data(good.utf8).write(to: main)

        let planFile = root.appendingPathComponent("p.tfplan")
        var lines: [String] = []
        for try await line in service.plan(TofuPlanRequest(), planFile: planFile, in: root, context: ExecutionContext()) {
            lines.append(ANSIText.strip(line.text))
        }
        #expect(lines.contains { $0.contains("terraform_data.a") })
        let plan = try await service.showPlan(planFile, in: root, context: ExecutionContext())
        #expect(plan.summary.compact == "+2")
        #expect(plan.changedOutputs.map(\.name) == ["id"])
        let b = try #require(plan.resourceChanges.first { $0.address == "terraform_data.b" })
        #expect(TofuAttributeDiff(b.change).rows.first { $0.name == "input" }?.isSensitive == true)
    }
}
