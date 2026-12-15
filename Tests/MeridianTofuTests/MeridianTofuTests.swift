import Foundation
import Testing
@testable import MeridianTofu

@Test func moduleLinks() {
    #expect(MeridianTofu.moduleName == "MeridianTofu")
}

@Suite struct TofuDetectionTests {
    private func folder(_ files: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for file in files {
            let url = root.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test func findsNestedConfiguration() throws {
        let root = try folder(["README.md", "envs/app/main.tf"])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(TofuDetection.containsConfiguration(in: root))
    }

    @Test func findsTofuFiles() throws {
        let root = try folder(["main.tofu"])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(TofuDetection.containsConfiguration(in: root))
    }

    @Test func ignoresModuleCachesAndOtherProjects() throws {
        let root = try folder(["src/app.swift", ".terraform/modules/vpc/main.tf", "node_modules/x/y.tf"])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!TofuDetection.containsConfiguration(in: root))
    }

    @Test func stopsBelowMaxDepth() throws {
        let deep = (0...TofuDetection.maxDepth).map { "d\($0)" }.joined(separator: "/") + "/main.tf"
        let root = try folder([deep])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!TofuDetection.containsConfiguration(in: root))
    }
}

/// Writes `files` (path to contents) under a new temporary folder.
func makeFolder(_ files: [String: String]) throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    for (path, contents) in files {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
    }
    return root
}

@Suite struct TofuRootFinderTests {
    /// An infrastructure repo: two environments calling shared modules, a
    /// module that calls another, a bootstrap root with only a provider,
    /// and an initialized folder with only resources.
    private let repo: [String: String] = [
        "envs/prod/main.tf": """
            terraform {
              backend "s3" {
                bucket = "state"
              }
              required_providers {
                aws = { source = "hashicorp/aws" }
              }
            }
            module "net" {
              source = "../../modules/net"
            }
            """,
        "envs/staging/main.tofu": """
            module "net" {
              source = "../../modules/net" # same module
            }
            """,
        "modules/net/main.tf": """
            module "subnets" {
              source = "./subnets"
            }
            resource "aws_vpc" "main" {}
            """,
        "modules/net/subnets/main.tf": "resource \"aws_subnet\" \"a\" {}\n",
        "bootstrap/providers.tf": "provider \"aws\" {\n  region = \"eu-west-1\"\n}\n",
        "scratch/main.tf": "resource \"x\" \"y\" {}\n",
        "scratch/.terraform/environment": "dev",
        "README.md": "# infra",
        "envs/prod/.terraform/modules/net/main.tf": "provider \"aws\" {}\n",
    ]

    @Test func findsRootsButNotTheirModules() throws {
        let root = try makeFolder(repo)
        defer { try? FileManager.default.removeItem(at: root) }
        let found = TofuRootFinder.find(in: root).map(\.path)
        #expect(found == ["bootstrap", "envs/prod", "envs/staging", "scratch"])
    }

    @Test func overridesReplaceTheSearch() throws {
        let root = try makeFolder(repo)
        defer { try? FileManager.default.removeItem(at: root) }
        let found = TofuRootFinder.find(in: root, overrides: ["./envs/prod/", "missing", "envs/prod", "."])
        #expect(found.map(\.path) == ["envs/prod", ""])
        #expect(found[1].displayName == root.lastPathComponent)
    }

    @Test func projectFolderCanBeARoot() throws {
        let root = try makeFolder(["main.tf": "terraform {\n  backend \"local\" {}\n}\n"])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(TofuRootFinder.find(in: root).map(\.path) == [""])
    }

    @Test func scanIgnoresCommentsAndNestedBlocks() {
        var scan = TofuFolderScan()
        scan.read("""
            # provider "aws" {}
            terraform {
              required_providers {
                aws = { source = "hashicorp/aws" }
              }
            }
            resource "x" "y" {
              provider = aws.east
              source = "./not-a-module"
            }
            module "a" { source = "./inline" }
            """, in: URL(fileURLWithPath: "/repo"))
        #expect(!scan.hasProvider)
        #expect(!scan.hasBackend)
        #expect(scan.moduleCalls == ["a"])
        #expect(scan.localSources.isEmpty)
    }
}

@Suite struct TofuInitTests {
    @Test func uninitializedFolderNeedsInit() throws {
        let root = try makeFolder(["main.tf": "terraform {\n  backend \"local\" {}\n}\n"])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(TofuInitStatus.check(root).reason?.contains(".terraform") == true)
    }

    @Test func folderWithNothingToInstallIsReady() throws {
        let root = try makeFolder(["main.tf": "resource \"terraform_data\" \"x\" {}\n"])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(TofuInitStatus.check(root) == .ready)
    }

    @Test func lockedProviderMustBeInstalled() throws {
        let lock = """
            provider "registry.opentofu.org/hashicorp/aws" {
              version     = "5.80.0"
              constraints = "~> 5.0"
              hashes = ["h1:x"]
            }
            """
        let root = try makeFolder([
            "main.tf": "provider \"aws\" {}\n",
            ".terraform.lock.hcl": lock,
            ".terraform/environment": "default",
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(TofuInitStatus.check(root).reason?.contains("hashicorp/aws 5.80.0") == true)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent(".terraform/providers/registry.opentofu.org/hashicorp/aws/5.80.0"),
            withIntermediateDirectories: true)
        #expect(TofuInitStatus.check(root) == .ready)
    }

    @Test func moduleCallsMustBeInstalled() throws {
        let manifest = #"{"Modules":[{"Key":"","Source":"","Dir":"."},{"Key":"net","Source":"./net","Dir":"net"}]}"#
        let root = try makeFolder([
            "main.tf": "module \"net\" {\n  source = \"./net\"\n}\nmodule \"dns\" {\n  source = \"./dns\"\n}\n",
            ".terraform/modules/modules.json": manifest,
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(TofuInitStatus.check(root).reason == "Module “dns” isn’t installed.")
    }

    /// What tofu 1.12 prints for a backend that was never initialized.
    @Test func recognizesInitErrors() {
        let stderr = "\u{1B}[31m╷\u{1B}[0m\u{1B}[0m\n\u{1B}[31m│\u{1B}[0m \u{1B}[0m\u{1B}[1m\u{1B}[31mError: \u{1B}[0m\u{1B}[0m"
            + "\u{1B}[1mBackend initialization required, please run \"tofu init\"\u{1B}[0m\n│ \n│ Reason: Initial configuration"
        #expect(TofuInitStatus.fromFailure(stderr)?.reason == "Backend initialization required, please run \"tofu init\".")
        #expect(TofuInitStatus.fromFailure("Error: No valid credential sources found") == nil)
    }

    @Test func stripsColourAndGutter() {
        #expect(TofuOutput.plain("\u{1B}[31m│\u{1B}[0m text\n╷\n╵") == "text\n\n")
    }
}

@Suite struct TofuWorkspaceTests {
    @Test func parsesList() {
        let list = TofuWorkspaces.parse("  default\n* staging\n  prod\n\n")
        #expect(list.names == ["default", "staging", "prod"])
        #expect(list.selected == "staging")
    }

    @Test func skipsTheOverrideNote() {
        let output = "  default\n* staging\n\n\n\nThe active workspace is being overridden using the TF_WORKSPACE environment\nvariable.\n"
        let list = TofuWorkspaces.parse(output)
        #expect(list.names == ["default", "staging"])
    }

    @Test func readsTheFoldersSelection() throws {
        let root = try makeFolder([".terraform/environment": "prod\n"])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(TofuWorkspaces.selected(in: root) == "prod")
        #expect(TofuWorkspaces.selected(in: root.appendingPathComponent("none")) == "default")
    }

    @Test func validatesNewNames() {
        let list = TofuWorkspaces(names: ["default", "prod"], selected: "default")
        #expect(list.problem(withNewName: "qa-1.eu") == nil)
        #expect(list.problem(withNewName: "prod") != nil)
        #expect(list.problem(withNewName: "a/b") != nil)
        #expect(list.problem(withNewName: ".hidden") != nil)
        #expect(list.problem(withNewName: "") == nil)
    }
}

@Suite struct TofuSourceTests {
    private let files: [String: String] = [
        "main.tf": """
            module "net" {
              source = "./modules/net"
            }
            data "aws_ami" "ubuntu" {}
            resource "aws_vpc" "main" {
            }
            """,
        "modules/net/vpc.tf": "\n\nresource \"aws_subnet\" \"private\" {\n  count = 2\n}\n",
    ]

    @Test func findsBlocksInRootAndLocalModules() throws {
        let root = try makeFolder(files)
        defer { try? FileManager.default.removeItem(at: root) }
        let vpcAddress = try #require(TofuAddress("aws_vpc.main"))
        let vpc = try #require(TofuSourceLocator.locate(vpcAddress, root: root))
        #expect(vpc.file.lastPathComponent == "main.tf")
        #expect(vpc.line == 5)
        let ami = TofuSourceLocator.locate(try #require(TofuAddress("data.aws_ami.ubuntu")), root: root)
        #expect(ami?.line == 4)
        let subnet = TofuSourceLocator.locate(try #require(TofuAddress("module.net.aws_subnet.private[1]")), root: root)
        #expect(subnet?.file.path.hasSuffix("modules/net/vpc.tf") == true)
        #expect(subnet?.line == 3)
        #expect(TofuSourceLocator.locate(try #require(TofuAddress("module.gone.aws_x.y")), root: root) == nil)
    }

    @Test func prefersTheModuleManifest() throws {
        let root = try makeFolder(files.merging([
            ".terraform/modules/modules.json": #"{"Modules":[{"Key":"net","Source":"git::x","Dir":".terraform/modules/net"}]}"#,
            ".terraform/modules/net/a.tf": "resource \"aws_subnet\" \"private\" {}\n",
        ]) { $1 })
        defer { try? FileManager.default.removeItem(at: root) }
        let subnet = TofuSourceLocator.locate(try #require(TofuAddress("module.net.aws_subnet.private[0]")), root: root)
        #expect(subnet?.file.path.hasSuffix(".terraform/modules/net/a.tf") == true)
    }

    @Test func picksSymbolsByType() {
        #expect(TofuResourceSymbol.symbol(for: "aws_s3_bucket") == "archivebox")
        #expect(TofuResourceSymbol.symbol(for: "aws_security_group") == "shield")
        #expect(TofuResourceSymbol.symbol(for: "google_compute_network") == "network")
        #expect(TofuResourceSymbol.symbol(for: "terraform_data") == "cube")
    }
}

@Suite struct TofuChangeRelevanceTests {
    private func project(_ files: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for file in files {
            let url = root.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        return root
    }

    @Test func unrelatedEditsDoNotCount() throws {
        let root = try project(["README.md", "docs/guide.md", "envs/prod/main.tf"])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!TofuDetection.mayAffectRoots("", project: root, knownRoots: ["envs/prod"]))
        #expect(!TofuDetection.mayAffectRoots("docs", project: root, knownRoots: ["envs/prod"]))
    }

    @Test func configurationFoldersAndRootsCount() throws {
        let root = try project(["envs/prod/main.tf", "modules/net/vars.tofu"])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(TofuDetection.mayAffectRoots("envs/prod", project: root, knownRoots: ["envs/prod"]))
        #expect(TofuDetection.mayAffectRoots("modules/net", project: root, knownRoots: ["envs/prod"]))
        #expect(TofuDetection.mayAffectRoots("envs/prod/.terraform", project: root, knownRoots: ["envs/prod"]))
    }

    @Test func aMissingRootCounts() throws {
        let root = try project(["README.md"])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(TofuDetection.mayAffectRoots("", project: root, knownRoots: ["envs/prod"]))
        #expect(TofuDetection.mayAffectRoots("envs", project: root, knownRoots: ["envs/prod"]))
    }
}
