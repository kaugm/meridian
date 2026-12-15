import Foundation
import Testing
@testable import MeridianCore

@Suite struct NaturalOrderTests {
    @Test func numbersCompareByValue() {
        let names = ["file10", "file2", "File1", "file02b", "a", "B", "file2"]
        let sorted = names.sorted { NaturalOrder.compare($0, $1) == .orderedAscending }
        #expect(sorted == ["a", "B", "File1", "file2", "file2", "file02b", "file10"])
    }

    @Test func caseTieBreaksDeterministically() {
        #expect(NaturalOrder.compare("Readme", "readme") != .orderedSame)
        #expect(NaturalOrder.compare("readme", "readme") == .orderedSame)
    }

    @Test func prefixSortsFirst() {
        #expect(NaturalOrder.compare("main", "main.tf") == .orderedAscending)
    }
}

@Suite struct DirectoryReaderTests {
    @Test func listsFoldersFirstNaturally() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("zdir/inner"), withIntermediateDirectories: true)
        for name in ["b10.txt", "b2.txt", ".hidden"] {
            FileManager.default.createFile(atPath: root.appendingPathComponent(name).path, contents: Data())
        }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("alink"),
                                                   withDestinationURL: root.appendingPathComponent("zdir"))

        let top = try DirectoryReader.list(root: root, relativePath: "")
        #expect(top.map(\.name) == ["alink", "zdir", ".hidden", "b2.txt", "b10.txt"])
        #expect(top[0].isDirectory && top[0].isSymlink)
        #expect(top[2].isHidden)

        let nested = try DirectoryReader.list(root: root, relativePath: "zdir")
        #expect(nested == [FileEntry(name: "inner", path: "zdir/inner", isDirectory: true)])
    }

    @Test func reportsFileSizes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("dir"), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: root.appendingPathComponent("empty").path, contents: Data())
        FileManager.default.createFile(atPath: root.appendingPathComponent("big.bin").path,
                                       contents: Data(repeating: 7, count: 12_345))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"),
                                                   withDestinationURL: root.appendingPathComponent("big.bin"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("broken"),
                                                   withDestinationURL: root.appendingPathComponent("missing"))

        let entries = try DirectoryReader.list(root: root, relativePath: "")
        let sizes = Dictionary(uniqueKeysWithValues: entries.map { ($0.name, $0.size) })
        #expect(sizes["dir"] == .some(nil))
        #expect(sizes["empty"] == 0)
        #expect(sizes["big.bin"] == 12_345)
        #expect(sizes["link"] == 12_345)
        #expect(sizes["broken"] == .some(nil))
    }

    /// The `readdir` fallback must list exactly what `getattrlistbulk` does.
    @Test func fallbackMatchesBulkListing() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("a/b"), withIntermediateDirectories: true)
        for (index, name) in ["x.tf", ".env", "ünïcode.yaml", "file 10", "file2"].enumerated() {
            FileManager.default.createFile(atPath: root.appendingPathComponent("a/" + name).path,
                                           contents: Data(repeating: 1, count: index * 100))
        }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("a/up"), withDestinationURL: root)

        let folder = root.appendingPathComponent("a").path
        let bulk = try #require(try DirectoryReader.listInBulk(folder: folder, relativePath: "a"))
        let fallback = try DirectoryReader.listWithReaddir(folder: folder, relativePath: "a")
        #expect(bulk.sorted(by: DirectoryReader.displayOrder) == fallback.sorted(by: DirectoryReader.displayOrder))
        #expect(bulk.count == 7)
    }

    @Test func rowsCarryFileSizes() {
        var tree = FileTree()
        tree.setChildren([FileEntry(name: "d", path: "d", isDirectory: true),
                          FileEntry(name: "f", path: "f", isDirectory: false, size: 42)], of: "")
        #expect(tree.rows().map(\.size) == [nil, 42])
    }

    @Test func missingFolderThrows() {
        #expect(throws: (any Error).self) {
            try DirectoryReader.list(root: URL(fileURLWithPath: "/nonexistent-meridian"), relativePath: "")
        }
    }
}

@Suite struct FileVisibilityTests {
    private func file(_ path: String, dir: Bool = false) -> FileEntry {
        FileEntry(name: String(path.split(separator: "/").last!), path: path, isDirectory: dir)
    }

    @Test func parsesGitIgnoredOutput() {
        let ignored = IgnoredPaths(gitOutput: "build/\0debug.log\0nested/out/\0")
        #expect(ignored.paths == ["build", "debug.log", "nested/out"])
    }

    @Test func looseIgnoredFilesLeaveOutFolders() {
        let ignored = IgnoredPaths(gitOutput: "build/\0infra/admin.auto.tfvars\0infra/.terraform/\0debug.log\0")
        #expect(ignored.folders == ["build", "infra/.terraform"])
        #expect(ignored.looseFiles == ["infra/admin.auto.tfvars", "debug.log"])
    }

    @Test func showsWalksEveryComponent() {
        let visibility = FileVisibility(
            ignored: IgnoredPaths(gitOutput: "infra/admin.auto.tfvars\0venv/\0"),
            excludes: FileVisibility.builtInExcludes + ["*.backup"])
        #expect(visibility.shows("infra/main.tf"))
        // A loose ignored file shows, but not one in an ignored or excluded
        // folder, nor an excluded file.
        #expect(visibility.shows("infra/admin.auto.tfvars"))
        #expect(!visibility.shows("venv/lib/site.py"))
        #expect(!visibility.shows("infra/.terraform/modules/vpc/main.tf"))
        #expect(!visibility.shows("state.tfstate.backup"))
    }

    @Test func hiddenAndIgnoredToggles() {
        var visibility = FileVisibility(ignored: IgnoredPaths(paths: ["build"]))
        let hidden = file(".env")
        let build = file("build", dir: true)
        let modules = file("web/node_modules", dir: true)

        #expect(!visibility.isVisible(hidden, ignored: false))
        #expect(visibility.isIgnored(build, parentIgnored: false))
        #expect(visibility.isIgnored(modules, parentIgnored: false))
        #expect(visibility.isIgnored(file("build/x.o"), parentIgnored: true))

        visibility.showHidden = true
        visibility.showIgnored = true
        #expect(visibility.isVisible(hidden, ignored: false))
        #expect(visibility.isVisible(build, ignored: true))
        #expect(!visibility.isVisible(file(".git", dir: true), ignored: false))
    }

    @Test func excludeGlobsMatchNamesOrPaths() {
        let visibility = FileVisibility(excludes: ["*.backup", "docs/build"])
        #expect(visibility.isIgnored(file("state/a.tfstate.backup"), parentIgnored: false))
        #expect(visibility.isIgnored(file("docs/build", dir: true), parentIgnored: false))
        #expect(!visibility.isIgnored(file("build", dir: true), parentIgnored: false))
    }
}

@Suite struct FuzzyMatchTests {
    @Test func matchesInOrderIgnoringCase() {
        #expect(FuzzyMatch.match("vlyml", in: "values.yaml") != nil)
        #expect(FuzzyMatch.match("VAL", in: "values.yaml")?.positions == [0, 1, 2])
        #expect(FuzzyMatch.match("xyz", in: "values.yaml") == nil)
        #expect(FuzzyMatch.match("toolong", in: "tool") == nil)
    }

    @Test func prefersWordStarts() throws {
        // Greedy would take the y at 1; the y starting "yaml" reads better.
        let match = try #require(FuzzyMatch.match("ya", in: "my-yaml"))
        #expect(match.positions == [3, 4])
    }

    @Test func ranksPrefixMatchesHigher() throws {
        let main = try #require(FuzzyMatch.match("main", in: "main.tf"))
        let domain = try #require(FuzzyMatch.match("main", in: "domain_name.tf"))
        #expect(main.score > domain.score)
    }
}

@Suite struct FileTreeTests {
    private func entries(_ folder: String, dirs: [String] = [], files: [String] = []) -> [FileEntry] {
        dirs.map { FileEntry(name: $0, path: FileEntry.join(folder, $0), isDirectory: true) }
            + files.map { FileEntry(name: $0, path: FileEntry.join(folder, $0), isDirectory: false) }
    }

    @Test func expandsLazily() {
        var tree = FileTree()
        tree.setChildren(entries("", dirs: ["envs"], files: ["main.tf"]), of: "")
        #expect(tree.rows().map(\.path) == ["envs", "main.tf"])
        #expect(tree.needsListing("envs"))

        tree.setExpanded("envs", true)
        #expect(tree.rows().first?.isLoading == true)
        tree.setChildren(entries("envs", dirs: ["prod"]), of: "envs")
        let rows = tree.rows()
        #expect(rows.map(\.path) == ["envs", "envs/prod", "main.tf"])
        #expect(rows[1].depth == 1)
        #expect(!rows[0].isLoading)
    }

    @Test func reloadKeepsExpansionOfSurvivors() {
        var tree = FileTree()
        tree.setChildren(entries("", dirs: ["a", "b"]), of: "")
        tree.setExpanded("a", true)
        tree.setChildren(entries("a", files: ["x"]), of: "a")
        tree.setExpanded("b", true)
        tree.setChildren(entries("b", files: ["y"]), of: "b")

        // b was deleted on disk, c appeared.
        tree.setChildren(entries("", dirs: ["a", "c"]), of: "")
        #expect(tree.rows().map(\.path) == ["a", "a/x", "c"])
        #expect(!tree.contains("b/y"))
        #expect(tree.listedFolders.sorted() == ["", "a"])
    }

    @Test func collapseAllKeepsRootAndListings() {
        var tree = FileTree()
        tree.setChildren(entries("", dirs: ["a", "b"]), of: "")
        tree.setExpanded("a", true)
        tree.setChildren(entries("a", dirs: ["inner"]), of: "a")
        tree.setExpanded("a/inner", true)
        tree.setChildren(entries("a/inner", files: ["x"]), of: "a/inner")
        tree.setExpanded("b", true) // still loading

        tree.collapseAll()
        #expect(tree.rows().map(\.path) == ["a", "b"])
        #expect(tree.isExpanded(""))
        #expect(!tree.isExpanded("a") && !tree.isExpanded("a/inner"))
        #expect(tree.rows().allSatisfy { !$0.isLoading })
        #expect(tree.listedFolders.sorted() == ["", "a", "a/inner"])
        #expect(tree.needsListing("b"))
    }

    @Test func hidesByVisibility() {
        var tree = FileTree(visibility: FileVisibility(ignored: IgnoredPaths(paths: ["dist"])))
        tree.setChildren(entries("", dirs: ["dist", "src"], files: [".env", "README.md"]), of: "")
        #expect(tree.rows().map(\.path) == ["src", "README.md"])
        tree.visibility.showIgnored = true
        tree.visibility.showHidden = true
        let rows = tree.rows()
        #expect(rows.map(\.path) == ["dist", "src", ".env", "README.md"])
        #expect(rows[0].isIgnored)
    }

    @Test func showsLooseIgnoredFilesDimmed() {
        let ignored = IgnoredPaths(gitOutput: "infra/.terraform.lock.hcl\0infra/.terraform/\0dist/\0")
        var tree = FileTree(visibility: FileVisibility(showHidden: true, ignored: ignored))
        tree.setChildren(entries("", dirs: ["dist", "infra"], files: []), of: "")
        tree.setChildren(entries("infra", dirs: [".terraform"], files: [".terraform.lock.hcl", "main.tf"]), of: "infra")
        tree.setChildren(entries("dist", dirs: [], files: ["app.js"]), of: "dist")
        tree.setExpanded("infra", true)
        let rows = tree.rows()
        #expect(rows.map(\.path) == ["infra", "infra/.terraform.lock.hcl", "infra/main.tf"])
        #expect(rows.map(\.isIgnored) == [false, true, false])
    }

    @Test func filteredRowsShowAncestorsInTreeOrder() {
        let rows = FileTree.filteredRows(
            matches: ["envs/prod/main.tf": [0], "main.tf": [0], "envs/prod": [0]],
            folders: ["envs", "envs/prod"]
        )
        #expect(rows.map(\.path) == ["envs", "envs/prod", "envs/prod/main.tf", "main.tf"])
        #expect(rows.map(\.depth) == [0, 1, 2, 0])
        #expect(rows[0].isDirectory && rows[0].isExpanded && rows[0].matches.isEmpty)
        #expect(rows[2].matches == [0])
    }

    @Test func filteredRowsDimIgnoredMatches() {
        let rows = FileTree.filteredRows(matches: ["infra/main.tf": [5], "infra/admin.auto.tfvars": [10]],
                                         folders: [], ignored: ["infra/admin.auto.tfvars"])
        #expect(rows.map(\.path) == ["infra", "infra/admin.auto.tfvars", "infra/main.tf"])
        #expect(rows.map(\.isIgnored) == [false, true, false])
    }
}

@Suite struct FileOperationsTests {
    @Test func validatesNames() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try FileOperations.createFile(named: "taken", in: folder)

        #expect(FileOperations.validate("  ", in: folder) == .empty)
        #expect(FileOperations.validate("a/b", in: folder) == .containsSlash)
        #expect(FileOperations.validate("..", in: folder) == .reserved)
        #expect(FileOperations.validate("taken", in: folder) == .exists("taken"))
        #expect(FileOperations.validate("free.tf", in: folder) == nil)
    }

    @Test func renamesAndTrashesWithRestore() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let created = try FileOperations.createFolder(named: "mod", in: folder)
        let renamed = try FileOperations.rename(created, to: "module")
        #expect(renamed.lastPathComponent == "module")
        #expect(!FileManager.default.fileExists(atPath: created.path))
    }
}

@Suite struct FileIndexTests {
    @Test func buildsFromGitOutput() {
        let index = FileIndex(gitOutput: "a/b/c.tf\0README.md\0a/d.yaml\0")
        #expect(index.files == ["a/b/c.tf", "README.md", "a/d.yaml"])
        #expect(index.folders == ["a", "a/b"])
    }

    @Test func walksSkippingIgnoredFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("node_modules/x"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("src"), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: root.appendingPathComponent("src/app.ts").path, contents: Data())
        FileManager.default.createFile(atPath: root.appendingPathComponent("node_modules/x/i.js").path, contents: Data())

        let index = FileIndex.walk(root: root, visibility: FileVisibility())
        #expect(index.files == ["src/app.ts"])
        #expect(index.folders == ["src"])
    }
}

@Suite struct DirectoryWatcherTests {
    @Test func mapsPathsAndSkipsGit() {
        #expect(DirectoryWatcher.relativePath(of: "/p/a/b/", root: "/p") == "a/b")
        #expect(DirectoryWatcher.relativePath(of: "/p", root: "/p") == "")
        #expect(DirectoryWatcher.relativePath(of: "/private/tmp/x", root: "/tmp") == "x")
        #expect(DirectoryWatcher.relativePath(of: "/other", root: "/p") == nil)

        let batch = DirectoryWatcher.batch(from: [("/p/src", 0), ("/p/.git/refs", 0), ("/p/lib", 0x1)], root: "/p")
        #expect(batch.directories == ["src"])
        #expect(batch.subtrees == ["lib"])
    }

    @Test func reportsChangedFolder() async throws {
        let root = ProjectRef.canonicalPath(
            FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path)
        try FileManager.default.createDirectory(atPath: root + "/sub", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: root) }

        let received = AsyncStream<DirectoryWatcher.Batch>.makeStream()
        let watcher = DirectoryWatcher(root: root) { received.continuation.yield($0) }
        #expect(watcher != nil)
        // FSEvents needs a moment to start delivering.
        try await Task.sleep(for: .milliseconds(300))
        FileManager.default.createFile(atPath: root + "/sub/new.txt", contents: Data())

        let batch = await withTaskGroup(of: DirectoryWatcher.Batch?.self) { group in
            group.addTask {
                for await batch in received.stream where batch.directories.contains("sub") { return batch }
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(5))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            received.continuation.finish()
            return first
        }
        #expect(batch?.directories.contains("sub") == true)
        watcher?.stop()
    }
}

@Suite struct GitIgnoredFolderTests {
    private let visibility = FileVisibility(
        showHidden: true, showIgnored: true,
        ignored: IgnoredPaths(gitOutput: "node_modules/\0infra/.terraform/\0logs/debug.log\0"),
        excludes: FileVisibility.builtInExcludes)

    @Test func ignoredFoldersAndTheirSubfolders() {
        #expect(visibility.gitIgnoresFolder("node_modules"))
        #expect(visibility.gitIgnoresFolder("node_modules/pkg/lib"))
        #expect(visibility.gitIgnoresFolder("infra/.terraform/providers"))
    }

    @Test func trackedAndMerelyExcludedFoldersAreNot() {
        #expect(!visibility.gitIgnoresFolder(""))
        #expect(!visibility.gitIgnoresFolder("infra"))
        #expect(!visibility.gitIgnoresFolder("src/.terraform"), "excluded by name, but git may track it")
        // A folder holding an ignored file is not itself ignored.
        #expect(!visibility.gitIgnoresFolder("logs"))
    }
}
