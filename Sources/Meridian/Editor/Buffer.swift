import AppKit
import MeridianCore
import MeridianEditor
import MeridianSyntax

/// One open file in the editor: its text view, its on-disk baseline and
/// whether the two differ.
///
/// A buffer owns its `CodeEditorView` for as long as its tab is open, so
/// switching tabs keeps the caret, scroll position and undo history, and
/// its own `UndoManager`, so undo never crosses into another tab. A
/// `FileWatcher` follows the file on disk: when it changes, a clean buffer
/// reloads and a dirty one reports a conflict (`diskState`) for the banner.
@MainActor
@Observable
final class Buffer: Identifiable {
    /// What the tab shows.
    enum Content: Equatable {
        case loading
        case text
        case binary(fileSize: Int)
        case tooLarge(fileSize: Int)
        case unreadable(String)
    }

    /// How the file on disk relates to what the buffer was based on.
    enum DiskState: Equatable {
        case inSync
        /// Changed by someone else while the buffer had unsaved changes.
        case modified
        /// Gone from disk; saving creates it again.
        case deleted
    }

    /// A per-buffer indentation choice from the status strip, over Settings.
    struct Indentation: Equatable {
        var width: Int
        var insertSpaces: Bool
    }

    /// Where the caret is, for the status strip.
    struct Cursor: Equatable {
        var line = 1
        var column = 1
        var selectionLength = 0
    }

    let id = UUID()
    /// Relative to the project, or absolute for a file outside it (Save As).
    private(set) var path: String
    private(set) var url: URL
    /// Replaced by the next single click in the tree; shown in italics.
    var isPreview: Bool
    private(set) var content: Content = .loading
    private(set) var isDirty = false
    /// Encoding, BOM and line endings for the next save.
    private(set) var format: TextFormat = .default
    private(set) var language: Language
    private(set) var isLargeFile = false
    /// The file had mixed line endings; saving makes them consistent.
    private(set) var hadMixedLineEndings = false
    private(set) var diskState: DiskState = .inSync
    private(set) var cursor = Cursor()
    var indentation: Indentation? {
        didSet { if indentation != oldValue { editorView?.update(configuration) } }
    }

    var name: String { (path as NSString).lastPathComponent }

    /// Called after every change to the text or the dirty state; the store
    /// promotes preview tabs and schedules recovery snapshots.
    @ObservationIgnored var onChange: ((Buffer) -> Void)?
    /// The app's items for the editor's context menu (Show File History).
    @ObservationIgnored var contextMenuItems: ((Buffer) -> [NSMenuItem])?
    /// Bumped by every edit, so recovery knows what it already saved.
    @ObservationIgnored private(set) var generation = 0
    @ObservationIgnored private(set) var editorView: CodeEditorView?
    @ObservationIgnored let undoManager = UndoManager()
    @ObservationIgnored private let settings: AppSettings
    /// The disk contents the buffer is based on; our own saves update it,
    /// so the watcher can tell them from outside changes.
    @ObservationIgnored private(set) var baseline: TextFile.Fingerprint?
    /// The text and format as last loaded or saved, to notice when undo
    /// returns to them. Not kept in large-file mode.
    @ObservationIgnored private var savedText: String?
    @ObservationIgnored private var savedFormat: TextFormat = .default
    @ObservationIgnored private var watcher: FileWatcher?
    @ObservationIgnored private var cleanCheck: Task<Void, Never>?
    @ObservationIgnored private var diskCheck: Task<Void, Never>?
    /// Recovered text to put in once the file has loaded.
    @ObservationIgnored private var pendingRecovery: RecoveryStore.Snapshot?

    init(path: String, url: URL, isPreview: Bool, settings: AppSettings) {
        self.path = path
        self.url = url
        self.isPreview = isPreview
        self.settings = settings
        language = Language.detect(fileName: url.lastPathComponent)
    }

    // MARK: Configuration

    /// The editor settings for this buffer: Settings, the language's comment
    /// token, the indentation override, and large-file mode.
    var configuration: EditorConfiguration {
        EditorConfiguration(
            font: settings.editorFont,
            tabWidth: indentation?.width ?? settings.tabWidth,
            insertSpaces: indentation?.insertSpaces ?? settings.insertSpaces,
            wrapsLines: settings.wrapLines && !isLargeFile,
            showsLineNumbers: settings.showLineNumbers,
            highlightsCurrentLine: !isLargeFile,
            lineComment: language.lineComment
        )
    }

    // MARK: Revealing

    /// Puts the caret on `line` and `column` (1-based, UTF-16), as a text
    /// search result asks. A tab that was just opened has no text or
    /// window yet, so this waits for both, for a second at most.
    func reveal(line: Int, column: Int) {
        Task {
            for _ in 0..<40 {
                if content == .text, let view = editorView, view.window != nil {
                    view.goTo(line: line, column: column)
                    return
                }
                if content != .text && content != .loading { return }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
    }

    // MARK: Loading

    /// Reads the file off the main actor and shows it.
    func load() {
        content = .loading
        let url = self.url
        Task {
            let loaded = await Task.detached(priority: .userInitiated) { TextFile.load(url) }.value
            show(loaded)
        }
    }

    /// Loads the file, then puts in text recovered after a crash (as one
    /// undoable edit, so undo returns to the file's contents).
    func restore(_ snapshot: RecoveryStore.Snapshot) {
        pendingRecovery = snapshot
        load()
    }

    private func show(_ loaded: TextFile.Loaded) {
        switch loaded {
        case .text(let contents):
            isLargeFile = contents.fingerprint.size >= TextFile.largeFileThreshold
            adopt(contents)
            let view = editorView ?? makeEditorView()
            view.setText(contents.text)
            updateColoring()
            content = .text
        case .binary(let size):
            content = .binary(fileSize: size)
        case .tooLarge(let size):
            content = .tooLarge(fileSize: size)
        case .unreadable(let message):
            if let snapshot = pendingRecovery {
                // The file is gone, but its unsaved text isn't.
                pendingRecovery = nil
                let view = editorView ?? makeEditorView()
                view.setText(snapshot.text)
                content = .text
                diskState = .deleted
                markEdited()
                return
            }
            content = .unreadable(message)
        }
        if let snapshot = pendingRecovery {
            pendingRecovery = nil
            if content == .text, let view = editorView {
                view.replaceAllText(with: snapshot.text)
                if snapshot.base != baseline { diskState = .modified }
                markEdited()
            }
        }
        startWatching()
    }

    /// Takes disk contents as the new baseline.
    private func adopt(_ contents: TextFile.Contents) {
        format = contents.format
        savedFormat = contents.format
        hadMixedLineEndings = contents.hadMixedLineEndings
        baseline = contents.fingerprint
        savedText = isLargeFile ? nil : contents.text
        isDirty = false
        diskState = .inSync
    }

    private func makeEditorView() -> CodeEditorView {
        let view = CodeEditorView(configuration: configuration)
        view.delegate = self
        // The window's theme (PaneStyle, ayu): background, text, caret,
        // selection, current line and line numbers.
        view.textView.backgroundColor = PaneStyle.backgroundColor
        view.scrollView.backgroundColor = PaneStyle.backgroundColor
        view.gutter.backgroundColor = PaneStyle.backgroundColor
        view.gutter.numberColor = PaneStyle.lineNumberColor
        view.gutter.currentNumberColor = PaneStyle.activeLineNumberColor
        view.textColor = PaneStyle.textColor
        view.textView.insertionPointColor = PaneStyle.accentColor
        view.textView.selectedTextAttributes = [.backgroundColor: PaneStyle.textSelectionColor]
        view.textView.currentLineColor = PaneStyle.currentLineColor
        editorView = view
        return view
    }

    /// Syntax colours for the file's language (by name, or a `#!` line),
    /// none in large-file mode. Kept when the language didn't change, so a
    /// rename doesn't reparse.
    private func updateColoring() {
        guard let view = editorView, let storage = view.textView.textStorage else { return }
        let text = storage.mutableString
        let firstLine = text.substring(with: text.lineRange(for: NSRange(location: 0, length: 0)))
        let language = isLargeFile ? nil
            : SyntaxLanguage.detect(fileName: url.lastPathComponent, firstLine: String(firstLine.prefix(200)))
        guard (view.coloring as? SyntaxColoring)?.language != language else { return }
        view.coloring = language.map(SyntaxColoring.init)
    }

    // MARK: Editing

    /// The buffer changed: it is dirty until a check finds it back at the
    /// saved text.
    private func markEdited() {
        generation += 1
        isDirty = true
        onChange?(self)
        scheduleCleanCheck()
    }

    /// After a pause, compares the text with what was saved, so undoing
    /// back to it clears the dirty dot. Lengths are compared first, which
    /// rules out almost every edit for free.
    private func scheduleCleanCheck() {
        cleanCheck?.cancel()
        guard savedText != nil else { return }
        cleanCheck = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self, let saved = self.savedText,
                  let storage = self.editorView?.textView.textStorage else { return }
            let clean = self.format == self.savedFormat && storage.length == saved.utf16.count
                && (storage.string as NSString).isEqual(to: saved)
            if clean != !self.isDirty {
                self.isDirty = !clean
                self.onChange?(self)
            }
        }
    }

    /// Status strip › Line Endings / Encoding.
    func setFormat(_ format: TextFormat) {
        guard format != self.format else { return }
        self.format = format
        markEdited()
    }

    /// The current text; nil unless a text file is loaded.
    var text: String? {
        content == .text ? editorView?.text : nil
    }

    // MARK: Saving

    /// Writes the buffer to its file and makes it the new baseline.
    func save() throws {
        guard let text else { return }
        baseline = try TextFile.write(text, format: format, to: url)
        savedText = isLargeFile ? nil : text
        savedFormat = format
        hadMixedLineEndings = false
        isDirty = false
        diskState = .inSync
        onChange?(self)
        if watcher == nil { startWatching() }
    }

    /// Save As: writes to `url` and makes this buffer that file.
    func save(as url: URL, path: String) throws {
        let old = self.url
        self.url = url
        self.path = path
        do {
            try save()
        } catch {
            self.url = old
            throw error
        }
        moved()
    }

    /// The file was renamed (from the tree): follow it.
    func rename(to url: URL, path: String) {
        self.url = url
        self.path = path
        moved()
    }

    private func moved() {
        language = Language.detect(fileName: url.lastPathComponent)
        editorView?.update(configuration)
        updateColoring()
        startWatching()
    }

    /// Revert to Saved, and the conflict banner's Reload: replaces the text
    /// with the file on disk.
    func reloadFromDisk() {
        let url = self.url
        Task {
            let loaded = await Task.detached(priority: .userInitiated) { TextFile.load(url) }.value
            guard case .text(let contents) = loaded, let view = editorView else {
                if case .unreadable = loaded { diskState = .deleted }
                return
            }
            view.replaceAllText(with: contents.text)
            adopt(contents)
            onChange?(self)
        }
    }

    /// The conflict banner's Keep Mine: the disk version becomes the
    /// baseline, so the next save overwrites it without asking again.
    func keepMine() {
        baseline = TextFile.fingerprint(of: url)
        diskState = baseline == nil ? .deleted : .inSync
        // Whatever was saved is no longer what is on disk.
        savedText = nil
        isDirty = true
        onChange?(self)
    }

    // MARK: Watching

    private func startWatching() {
        watcher?.stop()
        watcher = FileWatcher(path: url.path) { [weak self] in self?.fileChangedOnDisk() }
    }

    /// The watcher fired (it may fire several times for one save): after a
    /// moment, compare the file with the baseline.
    /// A burst of events restarts the wait; a check that has started
    /// reading always finishes (comparing is harmless to repeat).
    private func fileChangedOnDisk() {
        diskCheck?.cancel()
        diskCheck = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled, let url = self?.url else { return }
            let loaded = await Task.detached(priority: .utility) { TextFile.load(url) }.value
            self?.diskChanged(loaded)
        }
    }

    private func diskChanged(_ loaded: TextFile.Loaded) {
        guard content == .text, let view = editorView else { return }
        switch loaded {
        case .text(let contents):
            if contents.fingerprint == baseline {
                if diskState == .deleted { diskState = .inSync }
                return
            }
            if isDirty {
                diskState = .modified
            } else {
                // A clean buffer simply follows the file; undo still works.
                isLargeFile = contents.fingerprint.size >= TextFile.largeFileThreshold
                view.replaceAllText(with: contents.text)
                adopt(contents)
                onChange?(self)
            }
        case .unreadable:
            if !FileManager.default.fileExists(atPath: url.path) { diskState = .deleted }
        case .binary, .tooLarge:
            diskState = isDirty ? .modified : diskState
        }
    }

    /// Stops watching and pending work; the tab is closing.
    func close() {
        watcher?.stop()
        watcher = nil
        cleanCheck?.cancel()
        diskCheck?.cancel()
    }
}

// MARK: - CodeEditorViewDelegate

extension Buffer: CodeEditorViewDelegate {
    func editorTextDidChange(_ editor: CodeEditorView) {
        markEdited()
    }

    func editorSelectionDidChange(_ editor: CodeEditorView) {
        let position = editor.cursor
        let cursor = Cursor(line: position.line, column: position.column, selectionLength: position.selectionLength)
        if cursor != self.cursor { self.cursor = cursor }
    }

    func editorUndoManager(_ editor: CodeEditorView) -> UndoManager? {
        undoManager
    }

    func editorContextMenuItems(_ editor: CodeEditorView) -> [NSMenuItem] {
        contextMenuItems?(self) ?? []
    }
}
