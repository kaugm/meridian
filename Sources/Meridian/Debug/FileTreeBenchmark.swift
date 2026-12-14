import AppKit
import MeridianCore
import os
import QuartzCore

/// The Phase 02 file tree benchmark behind ADR 0005: is SwiftUI's `List`
/// fast enough for a 10k-entry folder, or does the tree need `NSOutlineView`?
///
/// Run with `Meridian --benchmark-file-tree <out.json>`. It builds a fixture
/// (10,000 files in one folder and a 20-level deep tree), times the core
/// steps, then drives a real project window: it expands the big folder and
/// measures the time until the first of its rows is on screen, then scrolls
/// through all rows one display frame at a time and records frame
/// intervals. The results go to the JSON file and the app quits.
@MainActor
enum FileTreeBenchmark {
    private static let log = Logger(subsystem: "dev.meridian.app", category: "benchmark")

    /// Called by every tree row as it appears; set only while measuring.
    static var rowAppeared: ((String) -> Void)?

    static let bigFolderSize = 10_000
    static let depth = 20

    /// The launch argument that starts the benchmark.
    static let argument = "--benchmark-file-tree"

    /// Runs the whole benchmark and quits.
    static func run(output: URL, app: AppModel) {
        Task {
            var results: [String: Any] = [:]
            do {
                let root = try makeFixture()
                results["fixture"] = root.path
                results["core"] = measureCore(root: root)
                results["ui"] = await measureUI(root: root, app: app)
            } catch {
                results["error"] = error.localizedDescription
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

    // MARK: Fixture

    /// `<tmp>/meridian-file-tree-fixture`: `big/` with 10k files, `deep/`
    /// nested 20 levels with 50 files each, and a few top-level files. Reused
    /// across runs.
    private static func makeFixture() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("meridian-file-tree-fixture")
        let manager = FileManager.default
        let big = root.appendingPathComponent("big")
        if (try? manager.contentsOfDirectory(atPath: big.path).count) == bigFolderSize { return root }
        try? manager.removeItem(at: root)
        try manager.createDirectory(at: big, withIntermediateDirectories: true)
        let kinds = ["tf", "yaml", "json", "md", "sh"]
        for index in 0..<bigFolderSize {
            // Unsorted, mixed-case names with numbers, so sorting does real work.
            let name = "\(index % 3 == 0 ? "Res" : "res")_\((index * 7919) % bigFolderSize)_\(index).\(kinds[index % kinds.count])"
            manager.createFile(atPath: big.appendingPathComponent(name).path, contents: nil)
        }
        var folder = root.appendingPathComponent("deep")
        for level in 0..<depth {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in 0..<50 {
                manager.createFile(atPath: folder.appendingPathComponent("l\(level)_f\(file).yaml").path, contents: nil)
            }
            folder = folder.appendingPathComponent("level\(level + 1)")
        }
        for name in ["main.tf", "README.md", ".meridian.toml"] {
            manager.createFile(atPath: root.appendingPathComponent(name).path, contents: nil)
        }
        return root
    }

    // MARK: Core

    /// Median milliseconds of `runs` executions of `body`.
    private static func median(_ runs: Int = 7, _ body: () -> Void) -> Double {
        var samples: [Double] = []
        let clock = ContinuousClock()
        for _ in 0..<runs {
            let start = clock.now
            body()
            let elapsed = clock.now - start
            samples.append(Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000)
        }
        samples.sort()
        return (samples[samples.count / 2] * 100).rounded() / 100
    }

    private static func measureCore(root: URL) -> [String: Any] {
        let big = root.appendingPathComponent("big")
        var entries: [FileEntry] = []
        let listAndSort = median { entries = (try? DirectoryReader.list(root: root, relativePath: "big")) ?? [] }
        // The listing alone, three ways (ADR 0020): getattrlistbulk with
        // sizes, the readdir + stat fallback, and bare readdir with no sizes
        // (how the tree listed folders before sizes were shown).
        let bulkList = median { _ = try? DirectoryReader.listInBulk(folder: big.path, relativePath: "big") }
        let readdirStatList = median { _ = try? DirectoryReader.listWithReaddir(folder: big.path, relativePath: "big") }
        let readdirOnlyList = median {
            guard let dir = opendir(big.path) else { return }
            var names: [String] = []
            while let item = readdir(dir) {
                names.append(withUnsafePointer(to: item.pointee.d_name) {
                    $0.withMemoryRebound(to: CChar.self, capacity: Int(item.pointee.d_namlen) + 1) { String(cString: $0) }
                })
            }
            closedir(dir)
            _ = names
        }

        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        let fileManager = median {
            let urls = (try? FileManager.default.contentsOfDirectory(at: big, includingPropertiesForKeys: keys)) ?? []
            var directories = 0
            for url in urls where (try? url.resourceValues(forKeys: Set(keys)).isDirectory) == true { directories += 1 }
            _ = directories
        }

        let names = entries.map(\.name).shuffled()
        let naturalSort = median { _ = names.sorted { NaturalOrder.compare($0, $1) == .orderedAscending } }
        let localizedSort = median { _ = names.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }

        var tree = FileTree()
        tree.setChildren((try? DirectoryReader.list(root: root, relativePath: "")) ?? [], of: "")
        tree.setExpanded("big", true)
        tree.setChildren(entries, of: "big")
        var rowCount = 0
        let flatten = median { rowCount = tree.rows().count }

        let index = FileIndex.walk(root: root, visibility: FileVisibility())
        let fuzzy = median(3) {
            var hits = 0
            for path in index.files where FuzzyMatch.match("res99", in: (path as NSString).lastPathComponent) != nil { hits += 1 }
            _ = hits
        }

        return [
            "entries": entries.count,
            "listAndSortMs": listAndSort,
            "bulkListMs": bulkList,
            "readdirStatListMs": readdirStatList,
            "readdirOnlyListMs": readdirOnlyList,
            "fileManagerListMs": fileManager,
            "naturalSortMs": naturalSort,
            "localizedStandardCompareSortMs": localizedSort,
            "flattenRowsMs": flatten,
            "rows": rowCount,
            "indexFiles": index.files.count,
            "fuzzyFilterMs": fuzzy,
        ]
    }

    // MARK: UI

    private static func measureUI(root: URL, app: AppModel) async -> [String: Any] {
        let ref = ProjectRef(path: root.path)
        app.open(path: root.path)

        // Wait for the window, its model and the root listing.
        guard let project = await waitFor(seconds: 10, { app.existingProjectModel(for: ref) }) else {
            return ["error": "project window did not open"]
        }
        project.show(.files)
        project.files.query = ""
        if project.files.isExpanded("big") { project.files.setExpanded("big", false) }
        _ = await waitFor(seconds: 10) { project.files.rows.contains { $0.path == "big" } ? true : nil }
        try? await Task.sleep(for: .milliseconds(800))

        // Expand: time until the first child row is on screen.
        let clock = ContinuousClock()
        let appeared = AsyncStream<ContinuousClock.Instant>.makeStream()
        rowAppeared = { path in
            if path.hasPrefix("big/") { appeared.continuation.yield(clock.now) }
        }
        let start = clock.now
        project.files.setExpanded("big", true)
        var firstRow: ContinuousClock.Instant?
        for await instant in appeared.stream {
            firstRow = instant
            break
        }
        rowAppeared = nil
        let expandMs = firstRow.map { milliseconds($0 - start) } ?? -1

        // Let layout settle, then scroll the list one step per display frame.
        try? await Task.sleep(for: .milliseconds(500))
        guard let window = NSApp.windows.first(where: { $0.title == ref.name }),
              let scrollView = findScrollView(in: window.contentView, containingTable: true)
        else {
            return ["expandToFirstRowMs": expandMs, "error": "list scroll view not found"]
        }
        let scroll = await ScrollDriver(scrollView: scrollView, window: window).run(seconds: 6, pointsPerFrame: 120)

        // External changes: create, rename and delete a file in the expanded
        // folder, and time each until the rows reflect it (FSEvents → reload).
        let events = await measureFileEvents(root: root, files: project.files)

        // Collapse: time for the rows to update.
        let collapseStart = clock.now
        project.files.setExpanded("big", false)
        await Task.yield()
        let collapseMs = milliseconds(clock.now - collapseStart)

        var result = scroll.merging(events) { first, _ in first }
        result["expandToFirstRowMs"] = expandMs
        result["collapseMs"] = collapseMs
        result["listView"] = String(describing: type(of: scrollView.documentView ?? NSView()))
        return result
    }

    private static func measureFileEvents(root: URL, files: FilesStore) async -> [String: Any] {
        let clock = ContinuousClock()
        let created = "big/aaa-benchmark-\(UUID().uuidString.prefix(6)).tf"
        let renamed = created.replacingOccurrences(of: "aaa-", with: "aab-")
        func time(_ change: () throws -> Void, until done: @escaping @MainActor () -> Bool) async -> Double {
            let start = clock.now
            do { try change() } catch { return -1 }
            let finished = await waitFor(seconds: 3, pollMilliseconds: 2) { done() ? true : nil }
            return finished == nil ? -1 : milliseconds(clock.now - start)
        }
        let manager = FileManager.default
        let create = await time({
            guard manager.createFile(atPath: root.appendingPathComponent(created).path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }, until: { files.rows.contains { $0.path == created } })
        let rename = await time({
            try manager.moveItem(at: root.appendingPathComponent(created), to: root.appendingPathComponent(renamed))
        }, until: { files.rows.contains { $0.path == renamed } && !files.rows.contains { $0.path == created } })
        let delete = await time({
            try manager.removeItem(at: root.appendingPathComponent(renamed))
        }, until: { !files.rows.contains { $0.path == renamed } })
        return [
            "fsCreateToRowMs": create,
            "fsRenameToRowMs": rename,
            "fsDeleteToRowMs": delete,
            "stillExpandedAfterEvents": files.isExpanded("big"),
        ]
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        let ms = Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
        return (ms * 100).rounded() / 100
    }

    static func waitFor<T>(seconds: Double, pollMilliseconds: Int = 50, _ check: @MainActor () -> T?) async -> T? {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if let value = check() { return value }
            try? await Task.sleep(for: .milliseconds(pollMilliseconds))
        }
        return nil
    }

    /// The list's scroll view: the one whose document is a table (SwiftUI's
    /// `List` is backed by `NSTableView`), preferring the tallest content.
    private static func findScrollView(in view: NSView?, containingTable: Bool) -> NSScrollView? {
        guard let view else { return nil }
        var best: NSScrollView?
        func visit(_ view: NSView) {
            if let scroll = view as? NSScrollView, scroll.documentView is NSTableView {
                if best == nil || (scroll.documentView?.frame.height ?? 0) > (best?.documentView?.frame.height ?? 0) {
                    best = scroll
                }
            }
            view.subviews.forEach(visit)
        }
        visit(view)
        return best
    }
}

/// Scrolls a scroll view by a fixed step on every display frame and
/// records how long each frame took, from the display link's timestamps.
@MainActor
private final class ScrollDriver: NSObject {
    private let scrollView: NSScrollView
    private let window: NSWindow
    private var link: CADisplayLink?
    private var timestamps: [CFTimeInterval] = []
    private var step: CGFloat = 0
    private var end: CFTimeInterval = 0
    private var continuation: CheckedContinuation<Void, Never>?

    init(scrollView: NSScrollView, window: NSWindow) {
        self.scrollView = scrollView
        self.window = window
    }

    func run(seconds: Double, pointsPerFrame: CGFloat) async -> [String: Any] {
        step = pointsPerFrame
        scrollView.contentView.scroll(to: .zero)
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            end = CACurrentMediaTime() + seconds
            let link = window.displayLink(target: self, selector: #selector(frame(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
            // With the display asleep the link never fires; don't wait forever.
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 5) { [weak self] in
                MainActor.assumeIsolated { self?.finish() }
            }
        }
        return summary()
    }

    private func finish() {
        link?.invalidate()
        link = nil
        continuation?.resume()
        continuation = nil
    }

    @objc private func frame(_ link: CADisplayLink) {
        timestamps.append(link.timestamp)
        let clip = scrollView.contentView
        let maxY = (scrollView.documentView?.frame.height ?? 0) - clip.bounds.height
        var origin = clip.bounds.origin
        origin.y += step
        if origin.y >= maxY { origin.y = 0 }
        clip.scroll(to: origin)
        scrollView.reflectScrolledClipView(clip)
        if link.timestamp >= end {
            finish()
        }
    }

    private func summary() -> [String: Any] {
        let intervals = zip(timestamps.dropFirst(), timestamps).map { ($0 - $1) * 1000 }
        guard !intervals.isEmpty else { return ["scrollFrames": 0] }
        let sorted = intervals.sorted()
        let expected = sorted[sorted.count / 2]
        let duration = (timestamps.last ?? 0) - (timestamps.first ?? 0)
        let dropped = intervals.filter { $0 > expected * 1.5 }.count
        func round(_ value: Double) -> Double { (value * 100).rounded() / 100 }
        return [
            "scrollFrames": timestamps.count,
            "scrollSeconds": round(duration),
            "scrollFPS": round(Double(intervals.count) / duration),
            "scrollMedianFrameMs": round(expected),
            "scrollP95FrameMs": round(sorted[Int(Double(sorted.count - 1) * 0.95)]),
            "scrollMaxFrameMs": round(sorted.last ?? 0),
            "scrollLongFrames": dropped,
            "displayFrameMs": round(expected),
            "documentHeight": Double(scrollView.documentView?.frame.height ?? 0),
        ]
    }
}
