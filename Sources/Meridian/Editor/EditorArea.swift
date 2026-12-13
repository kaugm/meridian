import AppKit
import MeridianCore
import SwiftUI

/// The editor area: a tab strip over the selected tab's content. In Phase
/// 02 every tab is a read-only preview; Phase 03 swaps the text view for the
/// editor.
struct EditorArea: View {
    let project: ProjectModel
    let settings: AppSettings

    private var editor: EditorStore { project.editor }

    var body: some View {
        VStack(spacing: 0) {
            if !editor.tabs.isEmpty {
                TabStrip(editor: editor)
                Divider()
            }
            if let tab = editor.selectedTab {
                TabContent(tab: tab, project: project, settings: settings)
                    .id(tab.path)
            } else {
                ContentUnavailableView("No File Open", systemImage: "doc.text",
                                       description: Text("Select a file in the sidebar to preview it."))
            }
        }
    }
}

/// The row of tabs. Preview tabs have italic titles; double-clicking one
/// keeps it.
private struct TabStrip: View {
    let editor: EditorStore

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(editor.tabs) { tab in
                    TabButton(tab: tab, isSelected: tab.path == editor.selectedPath,
                              select: { editor.selectedPath = tab.path },
                              keep: { editor.open(tab.path) },
                              close: { editor.close(tab.path) })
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
    let tab: EditorStore.Tab
    let isSelected: Bool
    let select: () -> Void
    let keep: () -> Void
    let close: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: FileIcon.symbol(for: tab.name))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(tab.name)
                .italic(tab.isPreview)
                .lineLimit(1)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .frame(width: 14, height: 14)
            }
            .buttonStyle(.borderless)
            .opacity(hovering || isSelected ? 1 : 0)
            .help("Close Tab")
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background(isSelected ? AnyShapeStyle(.background) : AnyShapeStyle(.clear))
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: keep)
        .onTapGesture(perform: select)
        .onHover { hovering = $0 }
        .help(tab.path)
    }
}

/// A tab's content: the text, a binary-file notice, or an error.
private struct TabContent: View {
    let tab: EditorStore.Tab
    let project: ProjectModel
    let settings: AppSettings

    var body: some View {
        switch tab.content {
        case nil:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .text(let text, let truncated, let size)?:
            VStack(spacing: 0) {
                if truncated {
                    HStack {
                        Image(systemName: "scissors")
                        Text("Showing the first \(ByteCountFormatter.string(fromByteCount: Int64(FilePreview.defaultLimit), countStyle: .file)) of \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)).")
                        Spacer()
                        if size <= Int64(FilePreview.fullLimit) {
                            Button("Open Full File") { project.editor.loadFull(tab.path) }
                        }
                    }
                    .font(.callout)
                    .controlSize(.small)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.yellow.opacity(0.12))
                    Divider()
                }
                PreviewTextView(text: text, font: settings.editorFont, wraps: settings.wrapLines)
            }
        case .binary(let size)?:
            ContentUnavailableView {
                Label("Binary File", systemImage: "doc.zipper")
            } description: {
                Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
            } actions: {
                Button("Open with Default App") {
                    NSWorkspace.shared.open(project.ref.url.appendingPathComponent(tab.path))
                }
            }
        case .unreadable(let message)?:
            ContentUnavailableView("Can’t Open File", systemImage: "exclamationmark.triangle",
                                   description: Text(message))
        }
    }
}

/// A read-only, selectable, monospaced text view on TextKit 2. SwiftUI's
/// `Text` can't show a megabyte of text, so this wraps `NSTextView` (ADR 0001).
struct PreviewTextView: NSViewRepresentable {
    let text: String
    let font: NSFont
    let wraps: Bool

    func makeNSView(context: Context) -> NSScrollView {
        let textView = NSTextView(usingTextLayoutManager: true)
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.documentView = textView
        apply(to: scrollView, textView: textView, textChanged: true)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        apply(to: scrollView, textView: textView, textChanged: textView.string != text)
    }

    private func apply(to scrollView: NSScrollView, textView: NSTextView, textChanged: Bool) {
        if textChanged { textView.string = text }
        textView.font = font
        textView.textColor = .textColor
        scrollView.hasHorizontalScroller = !wraps
        textView.isHorizontallyResizable = !wraps
        textView.textContainer?.widthTracksTextView = wraps
        if !wraps {
            textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        }
    }
}
