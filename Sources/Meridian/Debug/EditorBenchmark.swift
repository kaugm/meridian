import AppKit
import MeridianCore
import MeridianEditor
import os

/// The Phase 03 editor check: drives real buffers in a project window and
/// writes timings and outcomes for the acceptance criteria.
///
/// Run with `Meridian --benchmark-editor <out.json>`. It builds a fixture
/// (a 5 MB YAML file, a 50 MB log, a CRLF file), then measures typing in
/// the 5 MB file including display, opens the 50 MB file, checks that undo
/// back to the saved text clears the dirty state, that a CRLF file saves as
/// CRLF, that outside changes reload a clean buffer and flag a dirty one,
/// and that a dirty buffer gets a recovery snapshot. Then it quits.
@MainActor
enum EditorBenchmark {
    private static let log = Logger(subsystem: "dev.meridian.app", category: "benchmark")

    /// The launch argument that starts the benchmark.
    static let argument = "--benchmark-editor"

    static func run(output: URL, app: AppModel) {
        Task {
            var results: [String: Any] = [:]
            do {
                let root = try makeFixture()
                results["fixture"] = root.path
                results.merge(await measure(root: root, app: app)) { $1 }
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

    private static func makeFixture() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("meridian-editor-fixture")
        try? FileManager.default.removeItem(at: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var yaml = ""
        var index = 0
        while yaml.utf8.count < 5 * 1_048_576 {
            yaml += "service-\(index):\n  image: registry.example.com/team/app:\(index)\n  replicas: \(index % 7)\n  env:\n    - name: LEVEL\n      value: \"debug\"\n"
            index += 1
        }
        try yaml.write(to: root.appendingPathComponent("big.yaml"), atomically: true, encoding: .utf8)
        let line = String(repeating: "2026-12-12T10:00:00Z INFO request served path=/api/v1/items status=200 ", count: 1) + "\n"
        let block = String(repeating: line, count: 10_000)
        let handle = try FileHandle(forWritingTo: {
            let url = root.appendingPathComponent("huge.log")
            FileManager.default.createFile(atPath: url.path, contents: nil)
            return url
        }())
        while try handle.offset() < UInt64(50 * 1_048_576) { try handle.write(contentsOf: Data(block.utf8)) }
        try handle.close()
        try Data("one\r\ntwo\r\n".utf8).write(to: root.appendingPathComponent("crlf.txt"))
        try Data("key: original\n".utf8).write(to: root.appendingPathComponent("watched.yaml"))
        return root
    }

    // MARK: Measuring

    private static func measure(root: URL, app: AppModel) async -> [String: Any] {
        var results: [String: Any] = [:]
        let ref = ProjectRef(path: root.path)
        app.open(path: root.path)
        guard let project = await FileTreeBenchmark.waitFor(seconds: 10, { app.existingProjectModel(for: ref) }) else {
            return ["error": "project window did not open"]
        }
        let editor = project.editor
        try? await Task.sleep(for: .milliseconds(500))

        // Open and type in the 5 MB file.
        var start = ContinuousClock.now
        editor.open("big.yaml")
        guard let big = await loaded("big.yaml", editor) else { return ["error": "big.yaml did not load"] }
        results["open5MBMs"] = milliseconds(since: start)
        try? await Task.sleep(for: .milliseconds(300))
        if let view = big.editorView {
            results["typing5MB"] = typing(in: view)
            results["textKit2"] = view.textView.isOnTextKit2 && view.textView.textLayoutManager != nil
            results["lines5MB"] = view.lineIndex.lineCount
        }
        results["dirtyAfterTyping"] = big.isDirty
        while big.undoManager.canUndo { big.undoManager.undo() }
        results["cleanAfterUndoingAll"] = await FileTreeBenchmark.waitFor(seconds: 2) { big.isDirty ? nil : true } ?? false

        // The 50 MB file opens in large-file mode.
        start = .now
        editor.open("huge.log")
        if let huge = await loaded("huge.log", editor, seconds: 30) {
            results["open50MBMs"] = milliseconds(since: start)
            results["largeFileMode"] = huge.isLargeFile && !huge.configuration.wrapsLines
            if let view = huge.editorView { results["typing50MB"] = typing(in: view, keystrokes: 50) }
            while huge.undoManager.canUndo { huge.undoManager.undo() }
        }

        // CRLF survives an edit and a save.
        editor.open("crlf.txt")
        if let crlf = await loaded("crlf.txt", editor), let view = crlf.editorView {
            view.textView.setSelectedRange(NSRange(location: (view.text as NSString).length, length: 0))
            view.textView.insertText("three\n", replacementRange: view.textView.selectedRange())
            editor.save(crlf)
            results["crlfPreserved"] = (try? Data(contentsOf: root.appendingPathComponent("crlf.txt"))) == Data("one\r\ntwo\r\nthree\r\n".utf8)
        }

        // Outside changes: a clean buffer reloads, a dirty one is flagged.
        let watchedURL = root.appendingPathComponent("watched.yaml")
        editor.open("watched.yaml")
        if let watched = await loaded("watched.yaml", editor), let view = watched.editorView {
            start = .now
            try? Data("key: changed outside\n".utf8).write(to: watchedURL, options: .atomic)
            let reloaded = await FileTreeBenchmark.waitFor(seconds: 3) { view.text == "key: changed outside\n" ? true : nil }
            results["cleanReloadMs"] = reloaded == nil ? -1 : milliseconds(since: start)
            results["cleanAfterReload"] = !watched.isDirty

            view.textView.setSelectedRange(NSRange(location: 0, length: 0))
            view.textView.insertText("# mine\n", replacementRange: view.textView.selectedRange())
            try? await Task.sleep(for: .milliseconds(300))
            start = .now
            try? Data("key: changed again\n".utf8).write(to: watchedURL, options: .atomic)
            let flagged = await FileTreeBenchmark.waitFor(seconds: 3) { watched.diskState == .modified ? true : nil }
            results["dirtyConflictMs"] = flagged == nil ? -1 : milliseconds(since: start)
            results["dirtyTextKept"] = view.text.hasPrefix("# mine\n")

            // The dirty buffer is snapshotted for recovery.
            let snapshot = await FileTreeBenchmark.waitFor(seconds: 5) {
                RecoveryStore().snapshots(project: root.path).first { $0.path == watchedURL.path }
            }
            results["recoverySnapshot"] = snapshot?.text.hasPrefix("# mine\n") ?? false
        }

        // Closing the window with unsaved changes asks first (a sheet), and
        // the close button shows the edited dot.
        if let window = project.window {
            results["windowShowsEdited"] = window.isDocumentEdited
            window.performClose(nil)
            let sheet = await FileTreeBenchmark.waitFor(seconds: 2) { window.attachedSheet }
            results["closeAsksFirst"] = sheet != nil && window.isVisible
            if let sheet { window.endSheet(sheet, returnCode: .alertSecondButtonReturn) }  // Cancel
            try? await Task.sleep(for: .milliseconds(200))
            results["cancelKeepsWindow"] = window.isVisible && project.editor.hasUnsavedChanges
        }

        // A crash leaves snapshots; the next window offers them, and
        // restoring brings the text back, flagged if the file changed since.
        editor.writeSnapshots()
        try? await Task.sleep(for: .milliseconds(500))
        let next = EditorStore(root: root, settings: app.settings)
        results["recoveryOffered"] = next.recoverable.map { URL(fileURLWithPath: $0.path).lastPathComponent }.sorted()
        try? Data("key: changed after crash\n".utf8).write(to: watchedURL, options: .atomic)
        next.restoreRecovered()
        let restored = await FileTreeBenchmark.waitFor(seconds: 5) { () -> Buffer? in
            guard let buffer = next.buffer(for: "watched.yaml"), buffer.content == .text, buffer.isDirty else { return nil }
            return buffer
        }
        results["recoveryRestoresText"] = restored?.text?.hasPrefix("# mine\n") ?? false
        results["recoveryFlagsDiskChange"] = restored?.diskState == .modified
        next.discardChanges()
        next.tabs.forEach { next.close($0) }
        next.shutdown()

        // Leave nothing dirty, so quitting doesn't ask.
        editor.discardChanges()
        for buffer in editor.tabs { editor.close(buffer) }
        return results
    }

    /// Types `keystrokes` characters (a newline every 20) in the middle of
    /// the text, displaying the window after each, and reports per-keystroke
    /// times in milliseconds.
    private static func typing(in view: CodeEditorView, keystrokes: Int = 200) -> [String: Double] {
        let middle = view.lineIndex.lineCount / 2
        view.goTo(line: middle, column: 3)
        view.window?.displayIfNeeded()
        var times: [Double] = []
        for index in 0..<keystrokes {
            let start = ContinuousClock.now
            if index % 20 == 19 {
                view.textView.insertNewline(nil)
            } else {
                view.textView.insertText("x", replacementRange: view.textView.selectedRange())
            }
            view.window?.displayIfNeeded()
            times.append(milliseconds(since: start))
        }
        times.sort()
        return [
            "median": times[times.count / 2],
            "p95": times[Int(Double(times.count) * 0.95)],
            "max": times.last ?? 0,
        ]
    }

    private static func loaded(_ path: String, _ editor: EditorStore, seconds: Double = 10) async -> Buffer? {
        await FileTreeBenchmark.waitFor(seconds: seconds, pollMilliseconds: 10) {
            guard let buffer = editor.buffer(for: path), buffer.content == .text, buffer.editorView?.window != nil else { return nil }
            return buffer
        }
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        return (ms * 100).rounded() / 100
    }
}
