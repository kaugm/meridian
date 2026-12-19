import AppKit
import MeridianCore
import os

/// The editor area's tabs for one window, and the safety nets around them:
/// save prompts, crash recovery and reopening closed tabs.
///
/// Tabs follow REQUIREMENTS (Files): a single click in the tree shows a
/// file in the *preview tab* (italic title), which the next single click
/// replaces; editing it, double-clicking it, or opening the file makes it
/// permanent.
///
/// Recovery: while a buffer is dirty its text is written to
/// `RecoveryStore` two seconds after typing stops, and at least every 30
/// seconds during continuous typing. Saving, or closing without saving,
/// removes the snapshot; anything left when the project opens next was
/// lost to a crash and is offered back.
@MainActor
@Observable
final class EditorStore {
    nonisolated private static let log = Logger(subsystem: "dev.meridian.app", category: "editor")
    /// Recovery waits this long after the last edit…
    private static let snapshotIdle: Duration = .seconds(2)
    /// …but never longer than this while typing goes on.
    private static let snapshotInterval: Duration = .seconds(30)
    /// A large file (ADR 0002's size) is written at most this often: each
    /// snapshot rewrites the whole text, and every 2-second pause in a
    /// 50 MB log would put gigabytes an hour on the SSD (Phase 13).
    private static let largeSnapshotInterval: Duration = .seconds(60)

    /// The project folder.
    let root: URL
    private(set) var tabs: [Buffer] = []
    var selectedID: Buffer.ID? {
        didSet { if selectedID != oldValue { selectionChanged(selected) } }
    }
    /// Unsaved text left behind by a crash, waiting for Restore or Discard.
    private(set) var recoverable: [RecoveryStore.Snapshot] = []
    /// Set by Go › Go to Line; the editor area shows the prompt.
    var isGoToLinePresented = false
    /// The tab that should get keyboard focus once its editor is on screen
    /// (it may still be loading).
    var pendingFocus: Buffer.ID?

    /// The window, for sheets. Set by the editor area.
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let recovery: RecoveryStore
    /// Paths of closed tabs, most recent last (Reopen Closed Tab).
    @ObservationIgnored private var closedPaths: [String] = []
    @ObservationIgnored private var snapshotTask: Task<Void, Never>?
    @ObservationIgnored private var lastSnapshot = ContinuousClock.now
    /// The buffer generation each snapshot was taken at.
    @ObservationIgnored private var snapshotGenerations: [Buffer.ID: Int] = [:]
    /// When each large buffer's last snapshot was written.
    @ObservationIgnored private var largeSnapshotTimes: [Buffer.ID: ContinuousClock.Instant] = [:]

    init(root: URL, settings: AppSettings, recovery: RecoveryStore = RecoveryStore()) {
        self.root = root
        self.settings = settings
        self.recovery = recovery
        recoverable = recovery.snapshots(project: root.path)
    }

    // MARK: Lookup

    /// The frontmost tab.
    var selected: Buffer? {
        tabs.first { $0.id == selectedID }
    }

    /// Whether any tab has unsaved changes.
    var hasUnsavedChanges: Bool { tabs.contains(where: \.isDirty) }

    var dirtyBuffers: [Buffer] { tabs.filter(\.isDirty) }

    func buffer(for path: String) -> Buffer? {
        tabs.first { $0.path == path }
    }

    /// A tab's path for a URL: relative inside the project, absolute outside.
    func path(for url: URL) -> String {
        let file = url.standardizedFileURL.path
        let base = root.standardizedFileURL.path
        return file.hasPrefix(base + "/") ? String(file.dropFirst(base.count + 1)) : file
    }

    private func url(for path: String) -> URL {
        path.hasPrefix("/") ? URL(fileURLWithPath: path) : root.appendingPathComponent(path)
    }

    // MARK: Opening

    /// Shows `path` in the preview tab: selects its tab if already open,
    /// otherwise replaces the current preview tab (or adds one). Focus stays
    /// where it is, so arrowing through the tree keeps working.
    func preview(_ path: String) {
        if let buffer = buffer(for: path) {
            selectedID = buffer.id
            return
        }
        let buffer = makeBuffer(path, isPreview: true)
        if let index = tabs.firstIndex(where: \.isPreview) {
            let old = tabs[index]
            tabs[index] = buffer
            old.close()
            didClose(old)
        } else {
            tabs.append(buffer)
        }
        selectedID = buffer.id
        buffer.load()
    }

    /// Opens `path` as a permanent tab, promoting its preview tab if it has
    /// one, and puts focus in the editor.
    func open(_ path: String) {
        if let buffer = buffer(for: path) {
            buffer.isPreview = false
            select(buffer)
            return
        }
        let buffer = makeBuffer(path, isPreview: false)
        tabs.append(buffer)
        select(buffer)
        buffer.load()
    }

    /// Reopens the tabs saved in `ProjectState` when the window opens, as
    /// permanent tabs in their old order. Files deleted since are skipped;
    /// each loads lazily like any other tab. Focus is left alone, since the
    /// window is still appearing.
    func restoreTabs(_ paths: [String], selected: String?) {
        for path in paths where buffer(for: path) == nil
            && FileManager.default.fileExists(atPath: url(for: path).path) {
            let buffer = makeBuffer(path, isPreview: false)
            tabs.append(buffer)
            buffer.load()
        }
        selectedID = selected.flatMap { buffer(for: $0)?.id } ?? tabs.first?.id
    }

    /// Makes `buffer` frontmost with keyboard focus.
    func select(_ buffer: Buffer) {
        selectedID = buffer.id
        pendingFocus = buffer.id
    }

    /// Extra items for a file's editor context menu, from other features
    /// (Git's Show File History, the Format commands); set by `ProjectModel`.
    @ObservationIgnored var contextMenuItems: (Buffer) -> [NSMenuItem] = { _ in [] }
    /// A buffer's check finished (or its tab closed); `ProjectModel` passes
    /// its problems to the window's `ProblemsStore`.
    @ObservationIgnored var analysisChanged: (Buffer) -> Void = { _ in }
    /// Problems another feature found in a file (`tofu validate`), for a
    /// buffer as it opens; `ProjectModel` updates open ones directly.
    @ObservationIgnored var externalDiagnostics: (String) -> [Diagnostic] = { _ in [] }
    /// A buffer's text was loaded or reloaded from disk (or its file
    /// moved), edited, or its tab closed; `ProjectModel` passes these on to the linters (ADR 0031).
    @ObservationIgnored var textLoaded: (Buffer) -> Void = { _ in }
    @ObservationIgnored var textEdited: (Buffer) -> Void = { _ in }
    @ObservationIgnored var didClose: (Buffer) -> Void = { _ in }
    /// Another tab was selected (the linters check a background tab once
    /// it is shown, Phase 13).
    @ObservationIgnored var selectionChanged: (Buffer?) -> Void = { _ in }
    /// A buffer was written to disk (validate on save, Phase 11).
    @ObservationIgnored var didSave: (Buffer) -> Void = { _ in }
    /// Rewrites a buffer's text before Save writes it (`tofu fmt` on save,
    /// Phase 11); nil when the buffer isn't formatted on save. The result
    /// replaces the text as one undoable edit.
    @ObservationIgnored var formatOnSave: (Buffer) -> ((String) async -> String?)? = { _ in nil }
    /// Format Document for files no built-in formatter handles: `tofu fmt`
    /// for OpenTofu files (Phase 11); nil for other files.
    @ObservationIgnored var toolFormatter: (Buffer) -> ((String) async throws -> String)? = { _ in nil }

    private func makeBuffer(_ path: String, isPreview: Bool) -> Buffer {
        let buffer = Buffer(path: path, url: url(for: path), isPreview: isPreview, settings: settings)
        buffer.onChange = { [weak self] in self?.bufferChanged($0) }
        buffer.contextMenuItems = { [weak self] buffer in self?.contextMenuItems(buffer) ?? [] }
        buffer.onAnalysis = { [weak self] buffer in self?.analysisChanged(buffer) }
        buffer.onTextLoaded = { [weak self] buffer in self?.textLoaded(buffer) }
        buffer.onEdit = { [weak self] buffer in self?.textEdited(buffer) }
        buffer.externalDiagnostics = externalDiagnostics(path)
        return buffer
    }

    /// Window › Show Previous/Next Tab (Shift-Command-[ / ]).
    func selectAdjacent(_ offset: Int) {
        guard !tabs.isEmpty else { return }
        let index = tabs.firstIndex { $0.id == selectedID } ?? 0
        select(tabs[(index + offset + tabs.count) % tabs.count])
    }

    /// Moves a dragged tab in front of `target` (or to the end).
    func move(_ id: Buffer.ID, before target: Buffer.ID?) {
        guard id != target, let from = tabs.firstIndex(where: { $0.id == id }) else { return }
        let buffer = tabs.remove(at: from)
        let to = target.flatMap { target in tabs.firstIndex { $0.id == target } } ?? tabs.count
        tabs.insert(buffer, at: to)
    }

    // MARK: Closing

    /// File › Close Tab (Command-W) and the tab's ×: asks first when the
    /// buffer has unsaved changes.
    func requestClose(_ buffer: Buffer) {
        guard buffer.isDirty else {
            close(buffer)
            return
        }
        SavePrompt.ask(
            "Do you want to save the changes you made to “\(buffer.name)”?",
            detail: "Your changes will be lost if you don’t save them.",
            saveTitle: "Save", in: window
        ) { [weak self] choice in
            guard let self else { return }
            switch choice {
            case .save: if self.save(buffer) { self.close(buffer) }
            case .discard: self.close(buffer)
            case .cancel: break
            }
        }
    }

    /// Closes a tab without asking, dropping its recovery snapshot.
    func close(_ buffer: Buffer) {
        guard let index = tabs.firstIndex(where: { $0.id == buffer.id }) else { return }
        buffer.close()
        tabs.remove(at: index)
        didClose(buffer)
        removeSnapshot(buffer)
        closedPaths.removeAll { $0 == buffer.path }
        closedPaths.append(buffer.path)
        if selectedID == buffer.id {
            selectedID = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)].id
        }
    }

    /// File › Reopen Closed Tab (Shift-Command-T).
    func reopenClosed() {
        while let path = closedPaths.popLast() {
            guard FileManager.default.fileExists(atPath: url(for: path).path) else { continue }
            open(path)
            return
        }
    }

    var canReopenClosed: Bool { !closedPaths.isEmpty }

    /// Stops every buffer's watcher and the snapshot timer; the window is
    /// closing. Snapshots stay unless `discardChanges` ran first, and text
    /// the timer hadn't written yet (a large file waits up to a minute) is
    /// written now, on the spot, so recovery has the latest edits.
    func shutdown() {
        snapshotTask?.cancel()
        if !discarded {
            for buffer in dirtyBuffers where snapshotGenerations[buffer.id] != buffer.generation {
                guard let text = buffer.text else { continue }
                do {
                    try recovery.save(.init(path: buffer.url.path, text: text, base: buffer.baseline), project: root.path)
                } catch {
                    Self.log.error("recovery snapshot failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
        tabs.forEach { $0.close() }
    }

    /// The user chose Don't Save for the whole window or app: forget the
    /// unsaved text for good.
    func discardChanges() {
        for buffer in dirtyBuffers { removeSnapshot(buffer) }
        snapshotTask?.cancel()
        discarded = true
    }

    /// Don't Save ran: closing writes no snapshot.
    @ObservationIgnored private var discarded = false

    // MARK: Saving

    /// Saves `buffer`, asking first when the file changed on disk, and
    /// shows an alert when writing fails. Returns whether it saved.
    @discardableResult
    func save(_ buffer: Buffer) -> Bool {
        guard buffer.content == .text else { return false }
        if buffer.diskState == .modified, !confirmOverwrite(buffer) { return false }
        do {
            try buffer.save()
            didSave(buffer)
            return true
        } catch TextFile.WriteError.notRepresentable(let encoding) {
            return offerUTF8(buffer, encoding: encoding)
        } catch {
            showError("Couldn’t save “\(buffer.name)”.", detail: error.localizedDescription)
            return false
        }
    }

    /// File › Save (Command-S). With format on save for the file, the
    /// formatted text replaces the buffer's first (undoable), then it
    /// saves; a formatter that fails leaves the text as it is.
    func saveSelected() {
        guard let selected else { return }
        guard let formatter = formatOnSave(selected), let text = selected.text else {
            save(selected)
            return
        }
        Task {
            if let formatted = await formatter(text), formatted != text, selected.text == text,
               let view = selected.editorView {
                let caret = Self.offset(keepingLineOf: view.textView.selectedRange().location, from: text, in: formatted)
                view.replaceAllText(with: formatted, caret: caret, actionName: "Format")
            }
            save(selected)
        }
    }

    /// The offset in `new` on the same line (and column, clamped to the
    /// line) as `offset` in `old`: a formatter changes indentation and
    /// spacing within lines, so the caret stays on its line.
    static func offset(keepingLineOf offset: Int, from old: String, in new: String) -> Int {
        let oldText = old as NSString
        let prefix = oldText.substring(to: min(offset, oldText.length))
        let line = prefix.components(separatedBy: "\n").count - 1
        let lastBreak = (prefix as NSString).range(of: "\n", options: .backwards)
        let column = (prefix as NSString).length - (lastBreak.location == NSNotFound ? 0 : lastBreak.upperBound)
        let newText = new as NSString
        var start = 0
        for _ in 0..<line {
            let next = newText.range(of: "\n", range: NSRange(location: start, length: newText.length - start))
            guard next.location != NSNotFound else { return newText.length }
            start = next.upperBound
        }
        let lineEnd = newText.range(of: "\n", range: NSRange(location: start, length: newText.length - start))
        let length = (lineEnd.location == NSNotFound ? newText.length : lineEnd.location) - start
        return start + min(column, length)
    }

    /// File › Save All (Option-Command-S). Returns whether all saved.
    @discardableResult
    func saveAll() -> Bool {
        dirtyBuffers.allSatisfy { save($0) }
    }

    /// File › Save As… (Shift-Command-S).
    func saveSelectedAs() {
        guard let buffer = selected, buffer.content == .text else { return }
        let panel = NSSavePanel()
        panel.directoryURL = buffer.url.deletingLastPathComponent()
        panel.nameFieldStringValue = buffer.name
        panel.canCreateDirectories = true
        let handler: (NSApplication.ModalResponse) -> Void = { [weak self, weak buffer] response in
            guard response == .OK, let url = panel.url, let self, let buffer else { return }
            let path = self.path(for: url)
            if let existing = self.buffer(for: path), existing.id != buffer.id { self.close(existing) }
            do {
                self.removeSnapshot(buffer)
                try buffer.save(as: url, path: path)
                buffer.isPreview = false
            } catch {
                self.showError("Couldn’t save “\(url.lastPathComponent)”.", detail: error.localizedDescription)
            }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: handler) } else { handler(panel.runModal()) }
    }

    /// File › Revert to Saved: confirms, then reloads from disk.
    func revertSelected() {
        guard let buffer = selected, buffer.isDirty else { return }
        let alert = NSAlert()
        alert.messageText = "Revert “\(buffer.name)” to the saved version?"
        alert.informativeText = "Your current changes will be lost. You can undo this in the editor."
        alert.addButton(withTitle: "Revert")
        alert.addButton(withTitle: "Cancel")
        present(alert) { response in
            if response == .alertFirstButtonReturn { buffer.reloadFromDisk() }
        }
    }

    private func confirmOverwrite(_ buffer: Buffer) -> Bool {
        let alert = NSAlert()
        alert.messageText = "“\(buffer.name)” has been changed by another application."
        alert.informativeText = "Saving replaces those changes with yours."
        alert.addButton(withTitle: "Save Anyway")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func offerUTF8(_ buffer: Buffer, encoding: TextFormat.Encoding) -> Bool {
        let alert = NSAlert()
        alert.messageText = "“\(buffer.name)” can’t be saved as \(encoding.displayName)."
        alert.informativeText = "It contains characters that \(encoding.displayName) can’t store. Save it as UTF-8 instead?"
        alert.addButton(withTitle: "Save as UTF-8")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        buffer.setFormat(TextFormat(encoding: .utf8, hasBOM: false, lineEnding: buffer.format.lineEnding))
        return save(buffer)
    }

    // MARK: Tree changes

    /// Follows a rename in the tree: open tabs for the old path move along.
    func renamed(from old: String, to new: String) {
        for buffer in tabs where buffer.path == old || buffer.path.hasPrefix(old + "/") {
            let moved = new + buffer.path.dropFirst(old.count)
            removeSnapshot(buffer)
            buffer.rename(to: url(for: moved), path: moved)
            textLoaded(buffer)
            if buffer.isDirty { snapshotGenerations[buffer.id] = nil; scheduleSnapshot() }
        }
    }

    /// The file (or folder) was moved to the Trash from the tree: clean tabs
    /// close; dirty ones stay, marked as deleted, so nothing is lost.
    func removed(_ path: String) {
        for buffer in tabs where buffer.path == path || buffer.path.hasPrefix(path + "/") {
            if !buffer.isDirty { close(buffer) }
        }
    }

    // MARK: Recovery

    /// The restore banner's Restore: reopens each file with its unsaved text.
    func restoreRecovered() {
        for snapshot in recoverable {
            let path = path(for: URL(fileURLWithPath: snapshot.path))
            let buffer = buffer(for: path) ?? {
                let buffer = makeBuffer(path, isPreview: false)
                tabs.append(buffer)
                return buffer
            }()
            buffer.isPreview = false
            buffer.restore(snapshot)
            selectedID = buffer.id
        }
        recoverable = []
    }

    /// The restore banner's Discard.
    func discardRecovered() {
        for snapshot in recoverable { recovery.remove(file: snapshot.path, project: root.path) }
        recoverable = []
    }

    /// A buffer's text or dirty state changed.
    private func bufferChanged(_ buffer: Buffer) {
        if buffer.isDirty {
            buffer.isPreview = false
            scheduleSnapshot()
        } else {
            removeSnapshot(buffer)
        }
    }

    private func scheduleSnapshot() {
        // An edit after Don't Save (the close was then cancelled) is kept.
        discarded = false
        let now = ContinuousClock.now
        // Typing restarts the idle wait, unless the last snapshot is old.
        if snapshotTask != nil, now - lastSnapshot < Self.snapshotInterval - Self.snapshotIdle {
            snapshotTask?.cancel()
        } else if snapshotTask != nil {
            return
        }
        snapshotTask = Task { [weak self] in
            try? await Task.sleep(for: EditorStore.snapshotIdle)
            guard !Task.isCancelled else { return }
            self?.writeSnapshots()
        }
    }

    /// Writes a snapshot for each dirty buffer that changed since its last.
    /// The text is copied here and encoded off the main actor.
    func writeSnapshots() {
        snapshotTask = nil
        lastSnapshot = .now
        let project = root.path
        var pending: [RecoveryStore.Snapshot] = []
        var deferred: Duration?
        for buffer in dirtyBuffers where snapshotGenerations[buffer.id] != buffer.generation {
            if buffer.isLargeFile {
                let since = lastSnapshot - (largeSnapshotTimes[buffer.id] ?? .now - Self.largeSnapshotInterval)
                if since < Self.largeSnapshotInterval {
                    let wait = Self.largeSnapshotInterval - since
                    deferred = min(deferred ?? wait, wait)
                    continue
                }
                largeSnapshotTimes[buffer.id] = lastSnapshot
            }
            guard let text = buffer.text else { continue }
            snapshotGenerations[buffer.id] = buffer.generation
            pending.append(RecoveryStore.Snapshot(path: buffer.url.path, text: text, base: buffer.baseline))
        }
        if let deferred {
            snapshotTask = Task { [weak self] in
                try? await Task.sleep(for: deferred)
                guard !Task.isCancelled else { return }
                self?.writeSnapshots()
            }
        }
        guard !pending.isEmpty else { return }
        let store = recovery
        Task.detached(priority: .utility) {
            for snapshot in pending {
                do {
                    try store.save(snapshot, project: project)
                } catch {
                    EditorStore.log.error("recovery snapshot failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    private func removeSnapshot(_ buffer: Buffer) {
        snapshotGenerations[buffer.id] = nil
        largeSnapshotTimes[buffer.id] = nil
        recovery.remove(file: buffer.url.path, project: root.path)
    }

    // MARK: Find

    /// Edit › Find…: runs a find-bar action in the selected editor. The
    /// text view reads the action from its sender's tag.
    func performFind(_ action: NSTextFinder.Action) {
        guard let view = selected?.editorView else { return }
        view.focus()
        let sender = NSMenuItem()
        sender.tag = action.rawValue
        view.textView.performTextFinderAction(sender)
    }

    // MARK: Go to Line

    /// Go › Go to Line (Command-L).
    func showGoToLine() {
        guard selected?.content == .text else { return }
        if goToLinePopup?() == true { return }
        isGoToLinePresented = true
    }

    /// Opens the status bar's Go to Line popup over the caret item; set
    /// by the status bar. Returns false when the item isn't on screen, and
    /// the alert opens instead.
    @ObservationIgnored var goToLinePopup: (() -> Bool)?

    /// Moves the caret to "line" or "line:column" in the selected tab.
    /// Leading colons are allowed, so ":12:5" and "12:5" both work.
    func goTo(_ input: String) {
        let parts = input.split(separator: ":").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard let line = parts.first, let view = selected?.editorView else { return }
        view.goTo(line: line, column: parts.count > 1 ? parts[1] : 1)
        view.focus()
    }

    // MARK: Alerts

    func showError(_ message: String, detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        present(alert) { _ in }
    }

    private func present(_ alert: NSAlert, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        if let window {
            alert.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(alert.runModal())
        }
    }
}

/// The Save / Don't Save / Cancel question, shared by closing a tab, a
/// window and the app.
@MainActor
enum SavePrompt {
    enum Choice {
        case save
        case discard
        case cancel
    }

    /// Builds the alert with the standard buttons: Return saves,
    /// Command-D is Don't Save, Escape cancels.
    static func alert(_ message: String, detail: String, saveTitle: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: saveTitle)
        alert.addButton(withTitle: "Cancel")
        let discard = alert.addButton(withTitle: "Don’t Save")
        discard.keyEquivalent = "d"
        discard.keyEquivalentModifierMask = .command
        return alert
    }

    static func choice(for response: NSApplication.ModalResponse) -> Choice {
        switch response {
        case .alertFirstButtonReturn: .save
        case .alertThirdButtonReturn: .discard
        default: .cancel
        }
    }

    /// Asks as a sheet on `window` (or app-modal without one).
    static func ask(_ message: String, detail: String, saveTitle: String, in window: NSWindow?,
                    completion: @escaping (Choice) -> Void) {
        let alert = alert(message, detail: detail, saveTitle: saveTitle)
        if let window {
            alert.beginSheetModal(for: window) { completion(choice(for: $0)) }
        } else {
            completion(choice(for: alert.runModal()))
        }
    }

    /// The names of up to five files, for an alert's detail text.
    static func list(_ buffers: [Buffer]) -> String {
        let names = buffers.prefix(5).map { "“\($0.name)”" }
        let more = buffers.count > 5 ? " and \(buffers.count - 5) more" : ""
        return names.joined(separator: ", ") + more
    }
}
