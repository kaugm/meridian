import AppKit
import MeridianCore
import MeridianEditor
import SwiftUI

/// The editor area: the recovery banner and the selected tab's content
/// with its conflict banner. Its tabs are in the title bar (`TitleBar`) and
/// its caret position and file format menus in the window's status bar
/// (`StatusBar`); above the first line, scrolling with the text, the
/// file's path and who last edited the caret's line (`BlameHeader`).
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
            if let diff = project.git.diff {
                DiffArea(model: diff, git: project.git, settings: settings)
            } else if let commit = project.git.commitDetail {
                CommitDetailArea(model: commit, git: project.git)
            } else if let resource = project.tofu.detail {
                TofuResourceArea(detail: resource, tofu: project.tofu)
                    .id(resource.id)
            } else if project.tofu.showsPlan, let session = project.tofu.planSession {
                TofuPlanArea(session: session, tofu: project.tofu)
                    .id(session.id)
            } else if let preview = project.tofu.fmtPreview {
                TofuFmtArea(preview: preview, tofu: project.tofu, settings: settings)
                    .id(preview.id)
            } else if let buffer = editor.selected {
                BufferContent(buffer: buffer, project: project, settings: settings)
            } else {
                ContentUnavailableView("No File Open", systemImage: "doc.text",
                                       description: Text("Select a file in the Files pane to open it."))
            }
        }
        // Choosing a tab (or opening a file) leaves the diff.
        .onChange(of: editor.selectedID) {
            project.git.closeDetail()
            project.tofu.closeDetail()
            project.tofu.closePlanView()
            project.tofu.closeFmtPreview()
        }
        // A diff or commit opened from the Git pane takes the area from a
        // resource, a plan or a fmt preview.
        .onChange(of: project.git.diff != nil || project.git.commitDetail != nil) { _, showsGit in
            if showsGit {
                project.tofu.closeDetail()
                project.tofu.closePlanView()
                project.tofu.closeFmtPreview()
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
        case .text where buffer.isInspecting && buffer.inspector != nil:
            JSONInspectorView(model: buffer.inspector!, showInEditor: { line, column in
                buffer.toggleInspecting()
                buffer.reveal(line: line, column: column)
            }, trailing: ("Show Editor", { buffer.toggleInspecting() }))
        case .inspector(let size):
            if let inspector = buffer.inspector {
                JSONInspectorView(model: inspector, fileSize: size,
                                  trailing: size <= TextFile.maximumSize ? ("Open as Text", { buffer.openAsText() }) : nil)
            }
        case .text:
            VStack(spacing: 0) {
                if buffer.diskState != .inSync {
                    DiskBanner(buffer: buffer, editor: project.editor, git: project.git)
                    Divider()
                }
                EditorHost(buffer: buffer, configuration: buffer.configuration,
                           header: BlameHeader(buffer: buffer, git: project.git, context: project.executionContext,
                                               showsBlame: project.git.isRepository && !buffer.isLargeFile),
                           wantsFocus: project.editor.pendingFocus == buffer.id) {
                    project.editor.pendingFocus = nil
                }
                .task(id: GitMarkersKey(url: buffer.url, revision: project.git.statusRevision,
                                        isDirty: buffer.isDirty, repository: project.git.isRepository)) {
                    await updateGitMarkers()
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

    /// Marks lines changed since `HEAD` in the gutter (added, modified,
    /// and where lines were deleted), from the file as saved: they are read
    /// again on save and when git's status changes, not on every key.
    private func updateGitMarkers() async {
        let changes = await project.git.lineChanges(for: buffer.url)
        if Task.isCancelled { return }
        buffer.editorView?.gutter.markers = changes.map { change in
            let help = switch change.kind {
            case .added: "Added since the last commit"
            case .modified: "Changed since the last commit"
            case .deleted: "Lines deleted here since the last commit"
            }
            return GutterMarker(line: change.line, color: GitStyle.color(for: change.kind), help: help)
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
        formatByteCount(bytes)
    }
}

/// A file size as Finder shows it ("12 KB").
func formatByteCount(_ bytes: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
}

/// Shown when the file changed or disappeared on disk while the buffer has
/// unsaved changes. Compare (a diff of the two) arrives with Phase 06.
private struct DiskBanner: View {
    let buffer: Buffer
    let editor: EditorStore
    let git: GitStore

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
                Button("Compare") { git.compare(buffer) }
                    .help("Show how your unsaved text differs from the file on disk")
            }
        }
        .font(.callout)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.orange.opacity(0.12))
    }
}

/// What the gutter's git markers depend on: the file, git's status, and
/// whether the buffer was saved since.
private struct GitMarkersKey: Hashable {
    let url: URL
    let revision: Int
    let isDirty: Bool
    let repository: Bool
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
///
/// It also hosts `header` (the path and blame line) as the shown editor's
/// `headerView`, so it scrolls with the text. One hosting view moves from
/// editor to editor; the editor it leaves drops its header and the room
/// it kept for it.
private struct EditorHost: NSViewRepresentable {
    let buffer: Buffer
    let configuration: EditorConfiguration
    let header: BlameHeader
    /// Opening a tab (rather than previewing it) puts focus in the editor.
    let wantsFocus: Bool
    let focused: () -> Void

    /// The header's hosting view and the editor it is in.
    @MainActor final class Coordinator {
        let header: NSHostingView<BlameHeader>
        weak var editor: CodeEditorView?

        init(header: BlameHeader) {
            self.header = NSHostingView(rootView: header)
            // The editor sets its frame from its fitting size, which needs
            // the intrinsic size; without it the height came out near zero
            // and the text spilled out above the frame.
            self.header.sizingOptions = [.intrinsicContentSize]
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(header: header)
    }

    func makeNSView(context: Context) -> NSView {
        NSView()
    }

    /// The editor area left (no tab, or a non-text tab): the header leaves
    /// the last editor too, so neither keeps the other's buffer alive.
    static func dismantleNSView(_ container: NSView, coordinator: Coordinator) {
        coordinator.editor?.headerView = nil
        coordinator.editor = nil
    }

    func updateNSView(_ container: NSView, context: Context) {
        guard let editor = buffer.editorView else { return }
        editor.update(configuration)
        let coordinator = context.coordinator
        coordinator.header.rootView = header
        if coordinator.editor !== editor {
            coordinator.editor?.headerView = nil
            editor.headerView = coordinator.header
            coordinator.editor = editor
        }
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
