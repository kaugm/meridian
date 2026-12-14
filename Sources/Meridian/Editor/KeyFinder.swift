import AppKit
import MeridianFormats
import SwiftUI

/// Go › Go to Key (Shift-Command-O): a popup over the editor listing the
/// file's key paths with their values, narrowed as you type.
///
/// The outline is read off the main actor when the popup opens (a large
/// Helm values file or Kubernetes bundle takes a moment), and each query
/// is matched off it too, newest wins (`OutlineSearch`: fuzzy over paths,
/// or `key:` / `value:` to narrow). Choosing a row puts the caret on that
/// key. It has the status bar popups' look (ADR 0022) but sits near the
/// top of the editor and takes the keyboard, since it has a search field.
@MainActor @Observable
final class KeyFinderModel {
    /// One row: an entry, and in multi-document YAML the document's title.
    struct Row: Identifiable {
        let entry: OutlineEntry
        let document: String?
        var id: String { "\(entry.document):\(entry.line):\(entry.column):\(entry.path)" }
    }

    private(set) var isLoading = true
    private(set) var results: [Row] = []
    private(set) var highlighted = 0
    /// Why there is nothing to list: the file doesn't parse.
    private(set) var failure: String?
    var query = "" {
        didSet { if query != oldValue { search() } }
    }

    @ObservationIgnored private var entries: [OutlineEntry] = []
    @ObservationIgnored private var titles: [Int: String] = [:]
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    /// Reads the outline of `text`.
    func load(_ format: DataFormat, text: String, documents: [YAMLDocumentInfo]) {
        if documents.count > 1 {
            titles = Dictionary(documents.map { ($0.index, $0.title) }, uniquingKeysWith: { first, _ in first })
        }
        Task {
            let entries = await Task.detached(priority: .userInitiated) { format.outline(text) }.value
            self.entries = entries
            isLoading = false
            if entries.isEmpty {
                failure = format.analyze(text).hasErrors
                    ? "The \(format.displayName) has an error, so its keys can’t be listed."
                    : "No keys."
            }
            search()
        }
    }

    private func search() {
        searchTask?.cancel()
        let entries = entries
        let query = query
        searchTask = Task {
            let task = Task.detached(priority: .userInitiated) {
                OutlineSearch.filter(entries, query: query) { Task.isCancelled }
            }
            let found = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
            guard !Task.isCancelled else { return }
            results = found.map { Row(entry: $0, document: titles[$0.document]) }
            highlighted = 0
        }
    }

    func moveHighlight(by step: Int) {
        guard !results.isEmpty else { return }
        highlighted = min(max(highlighted + step, 0), results.count - 1)
    }

    var highlightedRow: Row? {
        results.indices.contains(highlighted) ? results[highlighted] : nil
    }

    func highlight(_ row: Row) {
        if let index = results.firstIndex(where: { $0.id == row.id }) { highlighted = index }
    }
}

// MARK: - Panel

/// The popup window: a borderless child panel of the project window that
/// can take the keyboard. Only one is open at a time; it closes on a
/// choice, Escape, or when it loses focus.
@MainActor
final class KeyFinder {
    private static var current: KeyFinder?

    private let panel: KeyPanel
    private let model = KeyFinderModel()
    private weak var parent: NSWindow?
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []
    private let choose: (OutlineEntry) -> Void

    /// Opens the finder over `editor` for `text`.
    static func present(over editor: NSView, format: DataFormat, text: String, documents: [YAMLDocumentInfo],
                        choose: @escaping (OutlineEntry) -> Void) {
        current?.close()
        guard let window = editor.window else { return }
        current = KeyFinder(over: editor, in: window, format: format, text: text, documents: documents, choose: choose)
    }

    private init(over editor: NSView, in window: NSWindow, format: DataFormat, text: String,
                 documents: [YAMLDocumentInfo], choose: @escaping (OutlineEntry) -> Void) {
        parent = window
        self.choose = choose
        panel = KeyPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.appearance = window.effectiveAppearance
        panel.isReleasedWhenClosed = false

        let host = NSHostingView(rootView: KeyFinderView(model: model, format: format) { [weak self] row in
            self?.pick(row)
        })
        panel.contentView = host
        let area = editor.window?.convertToScreen(editor.convert(editor.bounds, to: nil)) ?? window.frame
        let width = min(600, area.width - 40)
        let height = min(380, area.height - 60)
        panel.setFrame(NSRect(x: area.midX - width / 2, y: area.maxY - 12 - height, width: width, height: height),
                       display: true)
        window.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        startMonitoring()
        model.load(format, text: text, documents: documents)
    }

    private func pick(_ row: KeyFinderModel.Row) {
        close()
        choose(row.entry)
    }

    private func close() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        parent?.makeKey()
        if Self.current === self { Self.current = nil }
    }

    /// Up, Down, Return and Escape work the list; everything else types.
    private func startMonitoring() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.handle(event) ?? false }
            return handled ? nil : event
        }
        for name in [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: panel, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.close() }
            })
        }
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard event.window === panel else { return false }
        switch event.keyCode {
        case 53: close()                                         // Escape
        case 125: model.moveHighlight(by: 1)                    // Down
        case 126: model.moveHighlight(by: -1)                   // Up
        case 36, 76:                                             // Return, Enter
            if let row = model.highlightedRow { pick(row) }
        default: return false
        }
        return true
    }
}

/// A borderless panel that can be key, so its search field gets typing.
private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

// MARK: - Content

/// The finder's field and rows, in the status bar popups' style.
private struct KeyFinderView: View {
    let model: KeyFinderModel
    let format: DataFormat
    let choose: (KeyFinderModel.Row) -> Void

    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Go to key in \(format.displayName)", text: Binding(get: { model.query },
                                                                             set: { model.query = $0 }))
                    .textFieldStyle(.plain)
                    .focused($fieldFocused)
                    .font(.system(size: 13))
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            PaneStyle.divider.frame(height: 1)
            rows
            PaneStyle.divider.frame(height: 1)
            Text("key:name matches keys · value:text matches values · ↩ goes there")
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .frame(height: 22)
        }
        .font(PaneStyle.chromeFont(size: StatusBar.fontSize))
        .background(PaneStyle.background)
        .clipShape(RoundedRectangle(cornerRadius: StatusMenuPopup.cornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: StatusMenuPopup.cornerRadius).strokeBorder(PaneStyle.separator, lineWidth: 1)
        }
        .onAppear { DispatchQueue.main.async { fieldFocused = true } }
    }

    @ViewBuilder private var rows: some View {
        if model.isLoading {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let failure = model.failure {
            Text(failure).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.results.isEmpty {
            Text("No matching keys").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(model.results.enumerated()), id: \.element.id) { index, row in
                            rowView(row, isHighlighted: index == model.highlighted)
                                .id(row.id)
                        }
                    }
                    .padding(4)
                }
                .onChange(of: model.highlighted) {
                    if let row = model.highlightedRow { proxy.scrollTo(row.id) }
                }
            }
        }
    }

    private func rowView(_ row: KeyFinderModel.Row, isHighlighted: Bool) -> some View {
        Button {
            choose(row)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.entry.path).lineLimit(1).truncationMode(.head)
                    if let value = row.entry.value {
                        Text(value).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if let document = row.document {
                    Text(document).foregroundStyle(.tertiary).lineLimit(1)
                }
                Text("Ln \(row.entry.line)").foregroundStyle(.tertiary).monospacedDigit()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
            .background {
                if isHighlighted { RoundedRectangle(cornerRadius: 3).fill(PaneStyle.selectedTab) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if $0 { model.highlight(row) } }
    }
}
