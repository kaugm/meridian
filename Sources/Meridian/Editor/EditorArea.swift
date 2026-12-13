import AppKit
import MeridianCore
import MeridianEditor
import SwiftUI

/// The editor area: the recovery banner, a tab strip, the selected tab's
/// content with its conflict banner, and the status strip.
struct EditorArea: View {
    let project: ProjectModel
    let settings: AppSettings

    @State private var goToLineInput = ""

    private var editor: EditorStore { project.editor }

    var body: some View {
        VStack(spacing: 0) {
            if !editor.recoverable.isEmpty {
                RecoveryBanner(editor: editor)
                Divider()
            }
            if !editor.tabs.isEmpty {
                TabStrip(editor: editor)
                Divider()
            }
            if let buffer = editor.selected {
                BufferContent(buffer: buffer, project: project, settings: settings)
                if buffer.content == .text {
                    Divider()
                    StatusStrip(buffer: buffer, settings: settings)
                }
            } else {
                ContentUnavailableView("No File Open", systemImage: "doc.text",
                                       description: Text("Select a file in the sidebar to open it."))
            }
        }
        .alert("Go to Line", isPresented: Binding(get: { editor.isGoToLinePresented },
                                                 set: { editor.isGoToLinePresented = $0 })) {
            TextField("Line or line:column", text: $goToLineInput)
            Button("Go") {
                editor.goTo(goToLineInput)
                goToLineInput = ""
            }
            Button("Cancel", role: .cancel) { goToLineInput = "" }
        } message: {
            if let buffer = editor.selected, let view = buffer.editorView {
                Text("\(buffer.name) has \(view.lineIndex.lineCount) lines.")
            }
        }
    }
}

// MARK: - Tabs

/// The row of tabs. Preview tabs have italic titles; a dot marks unsaved
/// changes. Tabs can be dragged to reorder them.
private struct TabStrip: View {
    let editor: EditorStore

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(editor.tabs) { buffer in
                    TabButton(buffer: buffer, isSelected: buffer.id == editor.selectedID,
                              select: { editor.select(buffer) },
                              keep: { buffer.isPreview = false },
                              close: { editor.requestClose(buffer) })
                        .draggable(buffer.id.uuidString)
                        .dropDestination(for: String.self) { items, _ in
                            guard let id = items.first.flatMap(UUID.init(uuidString:)) else { return false }
                            editor.move(id, before: buffer.id)
                            return true
                        }
                    Divider()
                }
            }
        }
        .frame(height: 30)
        .background(.bar)
    }
}

/// One tab.
private struct TabButton: View {
    let buffer: Buffer
    let isSelected: Bool
    let select: () -> Void
    let keep: () -> Void
    let close: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: FileIcon.symbol(for: buffer.name))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(buffer.name)
                .italic(buffer.isPreview)
                .lineLimit(1)
            Button(action: close) {
                Group {
                    if buffer.isDirty && !hovering {
                        Circle().frame(width: 7, height: 7)
                    } else {
                        Image(systemName: "xmark").font(.caption2.weight(.semibold))
                    }
                }
                .frame(width: 14, height: 14)
            }
            .buttonStyle(.borderless)
            .opacity(hovering || isSelected || buffer.isDirty ? 1 : 0)
            .help(buffer.isDirty ? "Unsaved changes. Close Tab" : "Close Tab")
            .accessibilityLabel(buffer.isDirty ? "Close \(buffer.name), unsaved changes" : "Close \(buffer.name)")
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background(isSelected ? AnyShapeStyle(.background) : AnyShapeStyle(.clear))
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: keep)
        .onTapGesture(perform: select)
        .onHover { hovering = $0 }
        .help(buffer.path)
    }
}

// MARK: - Content

/// A tab's content: the editor (with a banner when the file changed on
/// disk), a binary or too-large notice, or an error.
private struct BufferContent: View {
    let buffer: Buffer
    let project: ProjectModel
    let settings: AppSettings

    var body: some View {
        switch buffer.content {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .text:
            VStack(spacing: 0) {
                if buffer.diskState != .inSync {
                    DiskBanner(buffer: buffer, editor: project.editor)
                    Divider()
                }
                EditorHost(buffer: buffer, configuration: buffer.configuration,
                           wantsFocus: project.editor.pendingFocus == buffer.id) {
                    project.editor.pendingFocus = nil
                }
            }
        case .binary(let size):
            notice("Binary File", systemImage: "doc.zipper", size: size)
        case .tooLarge(let size):
            notice("Too Large to Edit", systemImage: "doc.badge.ellipsis", size: size,
                   detail: "Meridian opens files up to \(Self.format(TextFile.maximumSize)).")
        case .unreadable(let message):
            ContentUnavailableView("Can’t Open File", systemImage: "exclamationmark.triangle",
                                   description: Text(message))
        }
    }

    private func notice(_ title: String, systemImage: String, size: Int, detail: String? = nil) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text([Self.format(size), detail].compactMap { $0 }.joined(separator: ". "))
        } actions: {
            Button("Open with Default App") { NSWorkspace.shared.open(buffer.url) }
        }
    }

    static func format(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

/// Shown when the file changed or disappeared on disk while the buffer has
/// unsaved changes. Compare (a diff of the two) arrives with Phase 06.
private struct DiskBanner: View {
    let buffer: Buffer
    let editor: EditorStore

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            if buffer.diskState == .deleted {
                Text("“\(buffer.name)” was deleted on disk. Saving creates it again.")
                Spacer()
                Button("Close Tab") { editor.close(buffer) }
            } else {
                Text("“\(buffer.name)” changed on disk, and you have unsaved changes.")
                Spacer()
                Button("Keep Mine") { buffer.keepMine() }
                Button("Reload") { buffer.reloadFromDisk() }
                Button("Compare") {}
                    .disabled(true)
                    .help("Arrives in Phase 06")
            }
        }
        .font(.callout)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.orange.opacity(0.12))
    }
}

/// Offers back unsaved text found from a previous session that crashed or
/// was killed.
private struct RecoveryBanner: View {
    let editor: EditorStore

    var body: some View {
        let count = editor.recoverable.count
        HStack(spacing: 10) {
            Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
            Text(count == 1
                 ? "Meridian found unsaved changes to “\((editor.recoverable[0].path as NSString).lastPathComponent)” from last time."
                 : "Meridian found unsaved changes to \(count) files from last time.")
            Spacer()
            Button("Discard") { editor.discardRecovered() }
            Button("Restore") { editor.restoreRecovered() }
                .keyboardShortcut(.defaultAction)
        }
        .font(.callout)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.blue.opacity(0.10))
    }
}

// MARK: - Editor host

/// Puts the selected buffer's `CodeEditorView` on screen. The views
/// themselves belong to the buffers; this container only swaps which one
/// it shows, so a tab switch keeps everything about the other tabs.
private struct EditorHost: NSViewRepresentable {
    let buffer: Buffer
    let configuration: EditorConfiguration
    /// Opening a tab (rather than previewing it) puts focus in the editor.
    let wantsFocus: Bool
    let focused: () -> Void

    func makeNSView(context: Context) -> NSView {
        NSView()
    }

    func updateNSView(_ container: NSView, context: Context) {
        guard let editor = buffer.editorView else { return }
        editor.update(configuration)
        if editor.superview !== container {
            container.subviews.forEach { $0.removeFromSuperview() }
            editor.frame = container.bounds
            editor.autoresizingMask = [.width, .height]
            container.addSubview(editor)
        }
        if wantsFocus {
            DispatchQueue.main.async {
                editor.focus()
                focused()
            }
        }
    }
}

/// Hands the hosting `NSWindow` to a closure once the view is in one.
struct WindowReader: NSViewRepresentable {
    let found: (NSWindow) -> Void

    final class ReaderView: NSView {
        var found: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { found?(window) }
        }
    }

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.found = found
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.found = found
    }
}

// MARK: - Status strip

/// Under the editor: caret position, selection, language, indentation,
/// encoding and line endings. The last three are menus that change this
/// file only.
private struct StatusStrip: View {
    let buffer: Buffer
    let settings: AppSettings

    var body: some View {
        HStack(spacing: 14) {
            Text("Ln \(buffer.cursor.line), Col \(buffer.cursor.column)")
                .monospacedDigit()
            if buffer.cursor.selectionLength > 0 {
                Text("\(buffer.cursor.selectionLength) selected").monospacedDigit()
            }
            if buffer.isLargeFile {
                Label("Large file: wrapping and highlighting off", systemImage: "tortoise")
                    .help("Files over \(BufferContent.format(TextFile.largeFileThreshold)) open as plain text.")
            }
            Spacer()
            Text(buffer.language.name)
            indentationMenu
            encodingMenu
            lineEndingMenu
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 10)
        .frame(height: 22)
        .background(.bar)
    }

    private var tabWidth: Int { buffer.indentation?.width ?? settings.tabWidth }
    private var insertSpaces: Bool { buffer.indentation?.insertSpaces ?? settings.insertSpaces }

    private var indentationMenu: some View {
        Menu(insertSpaces ? "Spaces: \(tabWidth)" : "Tabs: \(tabWidth)") {
            Picker("Indent Using", selection: Binding(
                get: { insertSpaces },
                set: { buffer.indentation = .init(width: tabWidth, insertSpaces: $0) }
            )) {
                Text("Spaces").tag(true)
                Text("Tabs").tag(false)
            }
            .pickerStyle(.inline)
            Picker("Width", selection: Binding(
                get: { tabWidth },
                set: { buffer.indentation = .init(width: $0, insertSpaces: insertSpaces) }
            )) {
                ForEach([2, 4, 8], id: \.self) { Text("\($0)").tag($0) }
            }
            .pickerStyle(.inline)
            if buffer.indentation != nil {
                Divider()
                Button("Use Settings") { buffer.indentation = nil }
            }
        }
        .fixedSize()
        .help("Indentation for this file")
    }

    private var encodingMenu: some View {
        Menu(buffer.format.encoding.displayName + (buffer.format.hasBOM && buffer.format.encoding == .utf8 ? " BOM" : "")) {
            Text("Save With Encoding")
            ForEach(TextFormat.Encoding.allCases, id: \.self) { encoding in
                Button(encoding.displayName) {
                    var format = buffer.format
                    format.encoding = encoding
                    // UTF-16 needs a BOM to be recognized; UTF-8 does without.
                    format.hasBOM = encoding == .utf16LittleEndian || encoding == .utf16BigEndian
                    buffer.setFormat(format)
                }
                .disabled(encoding == buffer.format.encoding)
            }
        }
        .fixedSize()
        .help("Encoding, applied on the next save")
    }

    private var lineEndingMenu: some View {
        Menu(buffer.format.lineEnding.displayName + (buffer.hadMixedLineEndings ? " (mixed)" : "")) {
            ForEach(TextFormat.LineEnding.allCases, id: \.self) { ending in
                Button(ending.displayName) {
                    var format = buffer.format
                    format.lineEnding = ending
                    buffer.setFormat(format)
                }
                .disabled(ending == buffer.format.lineEnding)
            }
        }
        .fixedSize()
        .help(buffer.hadMixedLineEndings
              ? "The file mixes line endings; saving uses \(buffer.format.lineEnding.displayName) throughout."
              : "Line endings, applied on the next save")
    }
}
