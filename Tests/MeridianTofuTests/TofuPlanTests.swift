import Foundation
import MeridianCore
import Testing
@testable import MeridianTofu

/// A fixture's bytes, from `Fixtures` beside this file.
func fixtureData(_ name: String) throws -> Data {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures").appendingPathComponent(name)
    return try Data(contentsOf: url)
}

/// `plan-basic.json` is `tofu show -json` of a real OpenTofu 1.12 plan over
/// `terraform_data` resources: a create, in-place updates (one sensitive),
/// a replacement forced by `triggers_replace`, a destroy of a resource gone
/// from the configuration, no-ops in a nested module, and outputs.
/// `plan-drift.json` is written by hand for what a local plan can't show:
/// drift, a data source read, create-before-destroy, forget, a move, an
/// import, a deposed object, nested objects with odd keys.
@Suite struct TofuPlanTests {
    let basic: TofuPlan
    let drift: TofuPlan

    init() throws {
        basic = try TofuPlan(data: try fixtureData("plan-basic.json"))
        drift = try TofuPlan(data: try fixtureData("plan-drift.json"))
    }

    func change(_ plan: TofuPlan, _ address: String) throws -> TofuResourceChange {
        try #require(plan.resourceChanges.first { $0.address == address && $0.deposed == nil })
    }

    // MARK: Parsing and actions

    @Test func readsTheRealPlan() throws {
        #expect(basic.formatVersion == "1.2")
        #expect(basic.resourceChanges.count == 10)
        #expect(!basic.errored)
        #expect(try change(basic, "terraform_data.new").action == .create)
        #expect(try change(basic, "terraform_data.update").action == .update)
        #expect(try change(basic, "terraform_data.replace").action == .replace)
        #expect(try change(basic, "terraform_data.gone").action == .delete)
        #expect(try change(basic, "terraform_data.keep").action == .noop)
        let srv = try change(basic, "module.app.terraform_data.srv[0]")
        #expect(srv.moduleAddress == "module.app")
        #expect(srv.localAddress == "terraform_data.srv[0]")
    }

    @Test func mapsEveryActionList() {
        #expect(TofuPlanAction(actions: ["create"]) == .create)
        #expect(TofuPlanAction(actions: ["update"]) == .update)
        #expect(TofuPlanAction(actions: ["delete", "create"]) == .replace)
        #expect(TofuPlanAction(actions: ["create", "delete"]) == .replace)
        #expect(TofuPlanAction(actions: ["delete"]) == .delete)
        #expect(TofuPlanAction(actions: ["read"]) == .read)
        #expect(TofuPlanAction(actions: ["forget"]) == .forget)
        #expect(TofuPlanAction(actions: ["no-op"]) == .noop)
    }

    @Test func explainsReasonsAndReplacementOrder() throws {
        let replaced = try change(basic, "terraform_data.replace")
        #expect(replaced.reason == "an attribute that forces replacement changed")
        #expect(!replaced.change.createsBeforeDestroying)
        #expect(replaced.change.replacePaths == [[.key("triggers_replace")]])
        #expect(try change(basic, "terraform_data.gone").reason == "it is no longer in the configuration")

        let web = try change(drift, "aws_instance.web")
        #expect(web.change.createsBeforeDestroying)
        #expect(try change(drift, "data.aws_ami.latest").reason
                == "its configuration depends on values known after apply")
        #expect(try change(drift, "aws_iam_role.app").previousAddress == "aws_iam_role.old")
        #expect(try change(drift, "aws_vpc.main").change.importingID == "vpc-1")
        let deposed = try #require(drift.resourceChanges.first { $0.deposed != nil })
        #expect(deposed.id != web.id)
        #expect(deposed.action == .delete)
    }

    // MARK: Summary and grouping

    @Test func summarizes() {
        let summary = basic.summary
        #expect(summary[.create] == 1)
        #expect(summary[.update] == 4)
        #expect(summary[.replace] == 1)
        #expect(summary[.delete] == 1)
        #expect(summary[.noop] == 3)
        #expect(summary.compact == "+1 ~4 ±1 −1")
        #expect(summary.sentence == "1 to create, 4 to update, 1 to replace, 1 to destroy")
        #expect(summary.actions == [.replace, .delete, .update, .create])

        #expect(drift.summary.compact == "~2 ±1 −1 ≤1 ⊘1")
        #expect(TofuPlanSummary().compact == "no changes")
        #expect(TofuPlanSummary().isEmpty)
    }

    @Test func groupsByModuleWithDestructiveChangesFirst() {
        let groups = basic.groups(by: .module)
        // The nested module has only no-ops, which are hidden.
        #expect(groups.map(\.id) == ["", "module.app"])
        #expect(groups[0].title == "Root module")
        #expect(groups[0].changes.map(\.address) == [
            "terraform_data.replace", "terraform_data.gone",
            "terraform_data.secret", "terraform_data.update", "terraform_data.new",
        ])
        #expect(groups[1].changes.map(\.address) == [
            "module.app.terraform_data.srv[0]", "module.app.terraform_data.srv[1]",
        ])
        #expect(drift.groups(by: .module).map(\.id) == ["", "module.db", "module.net"])
    }

    @Test func groupsByAction() {
        let groups = basic.groups(by: .action)
        #expect(groups.map(\.action) == [.replace, .delete, .update, .create])
        #expect(groups.map(\.title) == ["Replace", "Destroy", "Update", "Create"])
        #expect(groups[2].changes.count == 4)
    }

    @Test func separatesOutputsAndDrift() throws {
        #expect(basic.outputChanges.map(\.name) == ["id", "pw"])
        #expect(basic.changedOutputs.map(\.name) == ["pw"])
        #expect(basic.drift.isEmpty)

        #expect(drift.changedOutputs.map(\.name) == ["db_password", "vpc_id"])
        #expect(drift.drift.map(\.address) == ["aws_vpc.main"])
        let rows = TofuAttributeDiff(drift.drift[0].change).changed
        #expect(rows.map(\.name) == ["tags.env"])
    }

    @Test func rejectsWhatIsNotAPlan() {
        #expect(throws: TofuPlan.ParseError.notJSON) { try TofuPlan(data: Data("nope".utf8)) }
        #expect(throws: TofuPlan.ParseError.notAPlan) { try TofuPlan(data: Data("{}".utf8)) }
    }

    // MARK: Attribute diffs

    @Test func diffsAnUpdateDownToItsLeaves() throws {
        let diff = TofuAttributeDiff(try change(basic, "terraform_data.update").change)
        let byName = Dictionary(uniqueKeysWithValues: diff.rows.map { ($0.name, $0) })
        #expect(byName["input.tags.env"]?.kind == .changed)
        #expect(byName["input.tags.env"]?.before == .string("dev"))
        #expect(byName["input.tags.env"]?.after == .string("prod"))
        #expect(byName["input.tags.team"]?.kind == .unchanged)
        // A list of plain values stays one row.
        #expect(byName["input.ports"]?.kind == .changed)
        #expect(byName["input.ports"]?.before?.display == "[80, 443]")
        #expect(byName["input.ports"]?.after?.display == "[443]")
        #expect(byName["output"]?.afterUnknown == true)
        #expect(byName["output"]?.kind == .changed)
        #expect(byName["id"]?.kind == .unchanged)
        // Unset on both sides: not listed, as tofu doesn't.
        #expect(byName["triggers_replace"] == nil)
        #expect(diff.changed.map(\.name) == ["input.ports", "input.tags.env", "output"])
        #expect(diff.unchangedCount == 3)
    }

    @Test func marksWhatForcesReplacement() throws {
        let diff = TofuAttributeDiff(try change(basic, "terraform_data.replace").change)
        let forcing = diff.rows.filter(\.forcesReplacement)
        #expect(forcing.map(\.name) == ["triggers_replace"])
        #expect(forcing.first?.before?.display == "[1]")
        #expect(forcing.first?.after?.display == "[2]")
        let id = try #require(diff.rows.first { $0.name == "id" })
        #expect(id.afterUnknown && id.kind == .changed && !id.forcesReplacement)
    }

    @Test func listsCreatesAndDestroys() throws {
        let created = TofuAttributeDiff(try change(basic, "terraform_data.new").change)
        #expect(created.rows.map(\.name) == ["id", "input", "output"])
        #expect(created.rows.allSatisfy { $0.kind == .added })
        #expect(created.rows.filter(\.afterUnknown).map(\.name) == ["id", "output"])

        let destroyed = TofuAttributeDiff(try change(basic, "terraform_data.gone").change)
        #expect(!destroyed.rows.isEmpty)
        #expect(destroyed.rows.allSatisfy { $0.kind == .removed })
    }

    @Test func flagsSensitiveValues() throws {
        let secret = TofuAttributeDiff(try change(basic, "terraform_data.secret").change)
        let input = try #require(secret.rows.first { $0.name == "input" })
        #expect(input.isSensitive && input.beforeSensitive && input.afterSensitive)
        #expect(input.kind == .changed)
        #expect(!(secret.rows.first { $0.name == "id" }?.isSensitive ?? true))

        let db = TofuAttributeDiff(try change(drift, "module.db.aws_db_instance.main").change)
        #expect(db.changed.map(\.name) == ["password"])
        #expect(db.changed.first?.isSensitive == true)

        let output = try #require(basic.outputChanges.first { $0.name == "pw" })
        let rows = TofuAttributeDiff(output.change).rows
        #expect(rows.count == 1 && rows[0].path.isEmpty && rows[0].isSensitive)
    }

    @Test func walksNestedObjectsAndQuotesOddKeys() throws {
        let diff = TofuAttributeDiff(try change(drift, #"module.net.aws_subnet.private["a"]"#).change)
        #expect(diff.changed.map(\.name) == ["rules[1]", "tags.env"])
        #expect(diff.changed.first?.kind == .removed)
        #expect(diff.rows.contains { $0.name == #"tags["kubernetes.io/role"]"# && $0.kind == .unchanged })
        #expect(diff.rows.contains { $0.name == "rules[0].port" })
    }

    @Test func showsWhollyUnknownValues() throws {
        let read = TofuAttributeDiff(try change(drift, "data.aws_ami.latest").change)
        #expect(read.rows.filter(\.afterUnknown).map(\.name) == ["id", "image_id"])
        let output = try #require(drift.outputChanges.first { $0.name == "vpc_id" })
        let rows = TofuAttributeDiff(output.change).rows
        #expect(rows.count == 1 && rows[0].afterUnknown && rows[0].kind == .added)
    }

    // MARK: Values

    @Test func readsMasks() {
        let mask = TofuValue.object(["tags": .object(["env": .bool(true)]), "password": .bool(true)])
        #expect(mask.marks([.key("password")]))
        #expect(mask.marks([.key("password"), .key("deep")]))
        #expect(mask.marks([.key("tags"), .key("env")]))
        #expect(!mask.marks([.key("tags"), .key("team")]))
        #expect(!mask.marks([.key("id")]))
        #expect(mask.marksAnything)
        #expect(!TofuValue.object(["tags": .object([:])]).marksAnything)
    }

    @Test func displaysValuesAndPaths() {
        #expect(TofuValue.string("a\"b").display == #""a\"b""#)
        #expect(TofuValue.object(["b": .number("2"), "a": .bool(true)]).display == "{ a = true, b = 2 }")
        #expect(TofuValue.object(["x.y": .null]).display == #"{ "x.y" = null }"#)
        #expect(TofuPathComponent.display([.key("rules"), .index(0), .key("cidr")]) == "rules[0].cidr")
        #expect(TofuPathComponent.display([.key("tags"), .key("a/b")]) == #"tags["a/b"]"#)
        // Large numbers keep their digits.
        #expect(TofuValue(json: NSNumber(value: 1234567890123)) == .number("1234567890123"))
        #expect(TofuValue(json: NSNumber(value: true)) == .bool(true))
    }
}

// MARK: - Plan requests

@Suite struct TofuPlanRequestTests {
    let planFile = URL(fileURLWithPath: "/tmp/plans/plan-1.tfplan")

    @Test func buildsPlanArguments() {
        #expect(TofuPlanRequest().arguments(planFile: planFile)
                == ["plan", "-input=false", "-out=/tmp/plans/plan-1.tfplan"])
        let request = TofuPlanRequest(destroy: true, targets: [" aws_vpc.main ", "", #"module.net.aws_subnet.a["x"]"#],
                                      varFiles: ["prod.tfvars"])
        #expect(request.arguments(planFile: planFile) == [
            "plan", "-input=false", "-out=/tmp/plans/plan-1.tfplan", "-destroy",
            "-target=aws_vpc.main", #"-target=module.net.aws_subnet.a["x"]"#, "-var-file=prod.tfvars",
        ])
        #expect(TofuPlanRequest(refreshOnly: true).arguments(planFile: planFile).contains("-refresh-only"))
        #expect(request.description == "destroy all, 2 targets, prod.tfvars")
    }

    @Test func neverAddsNoColorOrApply() {
        let arguments = TofuPlanRequest(refreshOnly: true, targets: ["a.b"], varFiles: ["x.tfvars"])
            .arguments(planFile: planFile)
        #expect(arguments.first == "plan")
        #expect(!arguments.contains("-no-color"))
        #expect(CommandGuard.refusal(tool: "tofu", arguments: arguments) == nil)
    }

    @Test func refusesContradictoryOptions() {
        #expect(TofuPlanRequest(refreshOnly: true, destroy: true).problem != nil)
        #expect(TofuPlanRequest(targets: ["not an address"]).problem != nil)
        #expect(TofuPlanRequest(targets: [#"a.b["with space"]"#]).problem == nil)
        #expect(TofuPlanRequest().problem == nil)
    }

    @Test func findsVariableFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("varfiles-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = FileManager.default
        for folder in ["env", ".terraform", "env/deeper"] {
            try manager.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        for file in ["terraform.tfvars", "b.auto.tfvars", "prod.tfvars", "main.tf", "env/staging.tfvars.json",
                     ".terraform/x.tfvars", "env/deeper/no.tfvars"] {
            try Data().write(to: root.appendingPathComponent(file))
        }
        let found = TofuVarFile.find(in: root)
        #expect(found.map(\.path) == ["b.auto.tfvars", "terraform.tfvars", "env/staging.tfvars.json", "prod.tfvars"])
        #expect(found.map(\.isAutomatic) == [true, true, false, false])
    }
}

// MARK: - Validate and fmt

@Suite struct TofuValidationTests {
    @Test func parsesValidateJSON() throws {
        let validation = try #require(TofuValidation(json: try fixtureData("validate.json")))
        #expect(!validation.isValid)
        #expect(validation.errorCount == 2)
        #expect(validation.warningCount == 1)
        #expect(validation.entries[1].message == #"Deprecated attribute: The attribute "ami" is deprecated. Use image instead."#)
        #expect(validation.entries[2].filename == nil)
        #expect(TofuValidation(json: Data("Error: no".utf8)) == nil)
        let valid = try #require(TofuValidation(json: Data(#"{"valid":true,"diagnostics":[]}"#.utf8)))
        #expect(valid.isValid && valid.entries.isEmpty)
    }

    @Test func turnsDiagnosticsIntoEditorPositions() throws {
        let validation = try #require(TofuValidation(json: try fixtureData("validate.json")))
        let root = URL(fileURLWithPath: "/project/envs/prod")
        let main = root.appendingPathComponent("main.tf")
        let module = root.appendingPathComponent("modules/net/main.tf")
        let lines: [URL: [Int: String]] = [
            main: [14: #"module "net" {"#],
            // An emoji before the range: two UTF-16 units for one character.
            module: [2: #"   t = "😀" ami"#],
        ]
        let byFile = validation.diagnostics(root: root, fallback: main) { url, line in lines[url]?[line] }
        let mainProblems = try #require(byFile[main])
        #expect(mainProblems.count == 2)
        #expect(mainProblems[0].line == 14 && mainProblems[0].column == 14 && mainProblems[0].length == 1)
        #expect(mainProblems[0].severity == .error && mainProblems[0].source == "tofu")
        // Without a range: at the top of the fallback file.
        #expect(mainProblems[1].line == 1 && mainProblems[1].message.hasPrefix("Missing required provider"))
        let warning = try #require(byFile[module]?.first)
        #expect(warning.severity == .warning)
        #expect(warning.column == 13)
        #expect(warning.length == 3)
    }

    @Test func convertsCharacterColumns() {
        #expect(TofuValidation.utf16Column(1, in: "abc") == 1)
        #expect(TofuValidation.utf16Column(3, in: "é😀x") == 4)
        #expect(TofuValidation.utf16Column(5, in: nil) == 5)
        // Past the end of the line: counted on.
        #expect(TofuValidation.utf16Column(6, in: "ab") == 6)
    }

    @Test func readsFmtDiffs() throws {
        let check = TofuFmtCheck(output: String(decoding: try fixtureData("fmt-diff.txt"), as: UTF8.self))
        #expect(check.files.map(\.path) == ["main.tf", "modules/net/main.tf"])
        let first = check.files[0].diff
        #expect(first.hasPrefix("diff --git a/main.tf b/main.tf\n--- a/main.tf\n+++ b/main.tf\n@@ -3,7 +3,7 @@\n"))
        #expect(first.contains("+  default = \"dev\"\n"))
        #expect(!first.contains("modules/net"))
        #expect(check.files[1].diff.contains("+  type = string\n"))
        #expect(TofuFmtCheck(output: "").isFormatted)
        // `-check` without `-diff` lists names only.
        #expect(TofuFmtCheck(output: "a.tf\nb.tf\n").files.map(\.path) == ["a.tf", "b.tf"])
    }

    @Test func readsHunkCounts() {
        #expect(TofuFmtCheck.hunkCounts("@@ -3,7 +3,7 @@") ?? (0, 0) == (7, 7))
        #expect(TofuFmtCheck.hunkCounts("@@ -1 +1,2 @@") ?? (0, 0) == (1, 2))
    }
}
