import AppKit
import Darwin
import MeridianCore
import MeridianFormats
import MeridianGit
import MeridianTofu
import os

/// The Phase 13 benchmark for the budgets the other benchmarks don't
/// cover (ARCHITECTURE §5), with results recorded in `docs/PERFORMANCE.md`:
///
/// - **OpenTofu state with 5k resources:** parsing and indexing
///   `tofu show -json` output and building the tree's first level, in the
///   release build (the unit test checks the same under a second in debug).
/// - **Git status on a 10k-file repo:** a real project window on a fixture
///   repository whose 10,000 tracked files all change at once. It times
///   `git status` alone, then the window's refresh until the badges show
///   every change, while a main-actor heartbeat records the longest stall:
///   "never blocks the UI" means no stall a user would feel.
/// - **Memory:** the footprint with a window open, then with a 5 MB YAML
///   file and a 50 MB log open, after editing the log, and after closing
///   both (it should return close to where it started).
///
/// Launch time isn't measured here (this run opens its window late, on
/// purpose); `LaunchTiming` logs it on every ordinary launch.
///
/// Run with `Meridian --benchmark-budgets <out.json>`; it writes the
/// results and quits.
@MainActor
enum BudgetBenchmark {
    private static let log = Logger(subsystem: "dev.meridian.app", category: "benchmark")

    /// The launch argument that starts the benchmark.
    static let argument = "--benchmark-budgets"
    static let stateResources = 5_000
    static let gitFiles = 10_000

    /// Runs the whole benchmark and quits.
    static func run(output: URL, app: AppModel) {
        Task {
            var results: [String: Any] = [:]
            results["tofuState"] = measureState()
            do {
                results["gitStatus"] = await measureGit(root: try await makeGitFixture(), app: app)
            } catch {
                results["gitStatus"] = ["error": error.localizedDescription]
            }
            do {
                results["memory"] = await measureMemory(root: try makeMemoryFixture(), app: app)
            } catch {
                results["memory"] = ["error": error.localizedDescription]
            }
            results["os"] = ProcessInfo.processInfo.operatingSystemVersionString
            do {
                let data = try JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys])
                try data.write(to: output)
            } catch {
                log.error("could not write benchmark results: \(error.localizedDescription, privacy: .public)")
            }
            NSApp.terminate(nil)
        }
    }

    // MARK: OpenTofu state

    private static func measureState() -> [String: Any] {
        let text = stateJSON(count: stateResources)
        var state: TofuState?
        let parse = milliseconds { state = try? TofuState(showJSON: try JSONDocument(text: text)) }
        guard let state else { return ["error": "state did not parse"] }
        var items = 0
        let firstLevel = milliseconds { items = StateItem.items(of: state.root, in: state).count }
        let search = milliseconds {
            _ = TofuStateSearch.matches(in: state, query: TofuStateQuery("aws_subnet tags.env=prod"))
        }
        return [
            "resources": state.resources.count,
            "bytes": text.utf8.count,
            "parseAndIndexMs": parse,
            "firstLevelItems": items,
            "firstLevelMs": firstLevel,
            "attributeSearchMs": search,
        ]
    }

    /// `tofu show -json` output with `count` resources over a root module
    /// and nested child modules, each with a few attributes.
    private static func stateJSON(count: Int) -> String {
        let types = ["aws_s3_bucket", "aws_iam_role", "aws_subnet", "aws_security_group", "aws_instance"]
        var index = 0
        func resources(_ module: String, _ count: Int) -> String {
            var list: [String] = []
            for _ in 0..<count {
                let type = types[index % types.count]
                let address = (module.isEmpty ? "" : module + ".") + "\(type).r\(index)"
                list.append("""
                {"address":"\(address)","mode":"managed","type":"\(type)","name":"r\(index)",\
                "provider_name":"registry.opentofu.org/hashicorp/aws","schema_version":0,\
                "values":{"id":"id-\(index)","tags":{"env":"\(index % 2 == 0 ? "prod" : "staging")"},\
                "rules":[{"port":\(index % 1000),"cidr":"10.0.\(index % 255).0/24"}]},\
                "sensitive_values":{"tags":{},"rules":[{}]}}
                """)
                index += 1
            }
            return list.joined(separator: ",")
        }
        let perModule = count / 10
        let children = (0..<9).map { child in
            """
            {"address":"module.m\(child)","resources":[\(resources("module.m\(child)", perModule))]}
            """
        }.joined(separator: ",")
        let root = resources("", count - perModule * 9)
        return """
        {"format_version":"1.0","terraform_version":"1.9.0","values":{"root_module":{"resources":[\(root)],\
        "child_modules":[\(children)]}}}
        """
    }

    // MARK: Git status

    /// `<tmp>/meridian-git-fixture`: a repository with `gitFiles` committed
    /// files in 100 folders. Rebuilt when missing; reset to its commit on
    /// each run.
    private static func makeGitFixture() async throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("meridian-git-fixture")
        let manager = FileManager.default
        if manager.fileExists(atPath: root.appendingPathComponent(".git/HEAD").path) {
            try await git(["checkout", "--quiet", "--", "."], in: root)
            return root
        }
        try? manager.removeItem(at: root)
        for folder in 0..<100 {
            let url = root.appendingPathComponent("dir\(folder)")
            try manager.createDirectory(at: url, withIntermediateDirectories: true)
            for file in 0..<(gitFiles / 100) {
                try Data("key: \(file)\n".utf8).write(to: url.appendingPathComponent("f\(file).yaml"))
            }
        }
        try await git(["init", "--quiet"], in: root)
        try await git(["add", "."], in: root)
        try await git(["-c", "user.name=Bench", "-c", "user.email=bench@example.invalid", "commit", "--quiet", "-m", "fixture"], in: root)
        return root
    }

    /// Runs git for the fixture's setup, through `Exec` like everything else.
    private static func git(_ arguments: [String], in folder: URL) async throws {
        _ = try await Exec.shared.run("git", arguments, in: folder, options: ExecOptions(timeout: .seconds(120)))
    }

    private static func measureGit(root: URL, app: AppModel) async -> [String: Any] {
        var results: [String: Any] = [:]
        let context = ExecutionContext()
        guard let repository = await GitService.detect(in: root, context: context) else {
            return ["error": "fixture is not a repository"]
        }
        let service = GitService(repository: repository)

        // Open a window on the clean fixture and let it settle.
        let ref = ProjectRef(path: root.path)
        app.open(path: root.path)
        guard let project = await FileTreeBenchmark.waitFor(seconds: 10, { app.existingProjectModel(for: ref) }) else {
            return ["error": "project window did not open"]
        }
        _ = await FileTreeBenchmark.waitFor(seconds: 20) { project.git.status != nil ? true : nil }
        try? await Task.sleep(for: .seconds(2))

        // Change every tracked file, then time until the badges show them
        // all, watching the main actor for stalls meanwhile.
        let heartbeat = Heartbeat()
        heartbeat.start()
        let clock = ContinuousClock()
        let start = clock.now
        // Written off the main actor, as another app or `git checkout` would.
        let count = gitFiles
        await Task.detached {
            for folder in 0..<100 {
                let url = root.appendingPathComponent("dir\(folder)")
                for file in 0..<(count / 100) {
                    try? Data("key: \(file)\nchanged: true\n".utf8).write(to: url.appendingPathComponent("f\(file).yaml"))
                }
            }
        }.value
        let wrote = clock.now
        let shown = await FileTreeBenchmark.waitFor(seconds: 60, pollMilliseconds: 5) {
            (project.git.changes[.unstaged]?.count ?? 0) >= gitFiles ? clock.now : nil
        }
        try? await Task.sleep(for: .seconds(1))
        heartbeat.stop()
        results["writeFilesMs"] = ms(wrote - start)
        results["changesToBadgesMs"] = shown.map { ms($0 - wrote) } ?? -1
        results["unstagedChanges"] = project.git.changes[.unstaged]?.count ?? 0
        results["maxMainStallMs"] = heartbeat.maxStallMs
        results["mainStallsOver50Ms"] = heartbeat.stallsOver50

        // The pieces alone: git status, and building the badges from it.
        var status: GitStatus?
        results["gitStatusMs"] = await asyncMilliseconds { status = try? await service.status(context: context) }
        if let status {
            results["badgesMs"] = milliseconds { _ = GitBadges(status: status, prefix: repository.prefix) }
        }
        try? await git(["checkout", "--quiet", "--", "."], in: root)
        return results
    }

    /// Measures how late the main actor runs a 5 ms timer: any lateness is
    /// time the UI couldn't respond.
    @MainActor
    private final class Heartbeat {
        private(set) var maxStallMs = 0.0
        private(set) var stallsOver50 = 0
        private var task: Task<Void, Never>?

        func start() {
            task = Task { @MainActor [weak self] in
                let clock = ContinuousClock()
                while !Task.isCancelled {
                    let before = clock.now
                    try? await Task.sleep(for: .milliseconds(5))
                    let late = BudgetBenchmark.ms(clock.now - before) - 5
                    guard let self else { return }
                    if late > self.maxStallMs { self.maxStallMs = (late * 10).rounded() / 10 }
                    if late > 50 { self.stallsOver50 += 1 }
                }
            }
        }

        func stop() { task?.cancel() }
    }

    // MARK: Memory

    /// The app's memory footprint in MB, as Activity Monitor's Memory column
    /// shows it (`phys_footprint`).
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return -1 }
        return (Double(info.phys_footprint) / 1_048_576 * 10).rounded() / 10
    }

    /// `<tmp>/meridian-memory-fixture`: a 5 MB YAML file and a 50 MB log.
    private static func makeMemoryFixture() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("meridian-memory-fixture")
        let manager = FileManager.default
        if manager.fileExists(atPath: root.appendingPathComponent("huge.log").path) { return root }
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        var yaml = ""
        var index = 0
        while yaml.utf8.count < 5 * 1_048_576 {
            yaml += "service-\(index):\n  image: registry.example.com/team/app:\(index)\n  replicas: \(index % 7)\n"
            index += 1
        }
        try yaml.write(to: root.appendingPathComponent("big.yaml"), atomically: true, encoding: .utf8)
        let block = Data(String(repeating: "2026-12-12T10:00:00Z INFO request served path=/api/v1/items status=200\n",
                                count: 10_000).utf8)
        manager.createFile(atPath: root.appendingPathComponent("huge.log").path, contents: nil)
        let handle = try FileHandle(forWritingTo: root.appendingPathComponent("huge.log"))
        while try handle.offset() < UInt64(50 * 1_048_576) { try handle.write(contentsOf: block) }
        try handle.close()
        return root
    }

    /// Opens each file in a project window and reads the footprint after
    /// each step, then closes them: closing must give the memory back.
    private static func measureMemory(root: URL, app: AppModel) async -> [String: Any] {
        var results: [String: Any] = [:]
        let ref = ProjectRef(path: root.path)
        app.open(path: root.path)
        guard let project = await FileTreeBenchmark.waitFor(seconds: 10, { app.existingProjectModel(for: ref) }) else {
            return ["error": "project window did not open"]
        }
        try? await Task.sleep(for: .seconds(2))
        results["windowNoFilesMB"] = footprintMB()
        let editor = project.editor
        editor.open("big.yaml")
        _ = await FileTreeBenchmark.waitFor(seconds: 10) { editor.buffer(for: "big.yaml")?.editorView != nil ? true : nil }
        try? await Task.sleep(for: .seconds(2))
        results["with5MBYAMLMB"] = footprintMB()
        editor.open("huge.log")
        _ = await FileTreeBenchmark.waitFor(seconds: 20) { editor.buffer(for: "huge.log")?.editorView != nil ? true : nil }
        try? await Task.sleep(for: .seconds(2))
        results["plus50MBLogMB"] = footprintMB()
        type(into: editor.buffer(for: "huge.log"))
        // Long enough for the recovery snapshot of the edited file.
        try? await Task.sleep(for: .seconds(4))
        results["afterEditingLogMB"] = footprintMB()
        editor.discardChanges()
        let watched = closeAll(editor)
        try? await Task.sleep(for: .seconds(3))
        results["afterClosingMB"] = footprintMB()
        // The editors hold the text, so they are what must go. A closed
        // Buffer object itself can linger in SwiftUI's hover handling until
        // the next event; it holds nothing large by then.
        results["closedEditorsFreed"] = watched.views.allSatisfy { $0.object == nil }
        return results
    }

    /// Twenty keystrokes in the middle of the buffer. (Here and in
    /// `closeAll`, not inline, so the measuring task's own frame keeps no
    /// reference to a buffer or view and the "freed" checks are fair.)
    private static func type(into buffer: Buffer?) {
        guard let view = buffer?.editorView else { return }
        view.goTo(line: 1000, column: 1)
        for _ in 0..<20 { view.textView.insertText("x", replacementRange: view.textView.selectedRange()) }
    }

    /// Closes every tab and returns weak references to their editors, to
    /// check they are freed. Synchronous on purpose: a
    /// strong reference in an async frame can outlive its statement, and
    /// once made the check fail by itself.
    private static func closeAll(_ editor: EditorStore) -> (views: [Weak], count: Int) {
        let views = editor.tabs.map { Weak($0.editorView) }
        for buffer in editor.tabs { editor.close(buffer) }
        return (views, views.count)
    }

    /// A weak reference, for checking that something was freed.
    final class Weak {
        weak var object: AnyObject?
        init(_ object: AnyObject?) { self.object = object }
    }

    // MARK: Timing

    nonisolated static func ms(_ duration: Duration) -> Double {
        let value = Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
        return (value * 100).rounded() / 100
    }

    /// Median milliseconds of five runs.
    private static func milliseconds(_ body: () -> Void) -> Double {
        let clock = ContinuousClock()
        let samples = (0..<5).map { _ in ms(clock.measure(body)) }.sorted()
        return samples[2]
    }

    private static func asyncMilliseconds(_ body: () async -> Void) async -> Double {
        let clock = ContinuousClock()
        var samples: [Double] = []
        for _ in 0..<5 {
            let start = clock.now
            await body()
            samples.append(ms(clock.now - start))
        }
        return samples.sorted()[2]
    }
}
