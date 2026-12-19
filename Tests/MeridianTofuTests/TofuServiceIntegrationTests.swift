import Foundation
import MeridianCore
import Testing
@testable import MeridianTofu

/// Where tofu is installed, if it is.
let installedTofu: String? = ["/opt/homebrew/bin/tofu", "/usr/local/bin/tofu"]
    .first { FileManager.default.isExecutableFile(atPath: $0) }

/// Runs the real `tofu` (when installed) through `TofuService` on a small
/// root of `terraform_data` resources, which needs no provider downloads:
/// validate's diagnostics, that fmt lists the files it rewrites, and a plan streamed to a file and read back as JSON.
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

    @Test func fmtReportsTheFilesItRewrote() async throws {
        let root = try makeRoot([
            "main.tf": "variable \"env\" {\ndefault = \"dev\"\n}\n",
            "modules/net/main.tf": "variable \"x\" {\n  type=string\n}\n",
            "outputs.tf": "locals {\n  a = 1\n}\n",
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        let service = TofuService(exec: exec)
        let rewritten = try await service.fmt(in: root, context: ExecutionContext())
        #expect(rewritten.sorted() == ["main.tf", "modules/net/main.tf"])
        #expect(try String(contentsOf: root.appendingPathComponent("main.tf"), encoding: .utf8)
                == "variable \"env\" {\n  default = \"dev\"\n}\n")
        #expect(try await service.fmt(in: root, context: ExecutionContext()).isEmpty)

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
