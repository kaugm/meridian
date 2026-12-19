import SwiftUI

/// The editor's tabs and, at the right end, the + that makes a new file,
/// in a row of their own under the empty title bar (ADR 0045). It spans
/// the whole window; the editor and the side pane both start under it (ADR
/// 0037). A faint line runs under the tabs, and the focused tab's stretch
/// of it is coloured. The first tab and the + start and end where that
/// line does (ADR 0042).
struct TabBar: View {
    let project: ProjectModel
    let app: AppModel
    @Environment(\.windowEdgeInset) private var edgeInset

    /// The row's height, which the side pane's title rows share.
    static let height: CGFloat = 44
    /// The height of a tab.
    static let itemHeight: CGFloat = 28
    /// The font size of the tabs' names.
    static let itemFontSize: CGFloat = 12.5
    /// The square the + fits. Two points over Claude Code's 16 (ADR 0019):
    /// at 16 it reads faint and small beside the tabs' names.
    private static let iconSize: CGFloat = 18
    /// The +'s colour: darker than `.secondary`, which left it faint
    /// against the tabs' text.
    private static let iconColor = Color.primary.opacity(0.75)
    /// The least space between the tabs and the + button.
    private static let controlSpacing: CGFloat = 10

    private var editor: EditorStore { project.editor }

    var body: some View {
        let context = ActionContext(app: app, project: project)
        HStack(spacing: 0) {
            tabs
                .layoutPriority(1)
            Spacer(minLength: Self.controlSpacing)
            // Smaller in its square: a plus filling all 18 points
            // outweighs the tabs' names.
            ActionButton(MeridianCommands.newFile, context, iconSize: Self.iconSize, iconScale: Self.plusScale,
                         systemImage: "plus")
                .buttonStyle(.borderless)
                .foregroundStyle(Self.iconColor)
        }
        .padding(.leading, edgeInset)
        .padding(.trailing, edgeInset - Self.plusMargin)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.height)
        // Behind the tabs, so the focused tab's underline covers its stretch.
        .background(alignment: .bottom) { separator }
        .background(PaneStyle.background)
    }

    /// The plus's size in its square, and the empty space that leaves
    /// beside it, taken off the bar's inset so the plus itself, not its
    /// square, ends with the line.
    private static let plusScale: CGFloat = 0.72
    private static let plusMargin = iconSize * (1 - plusScale) / 2

    /// The line under the tab bar, one point high in `PaneStyle.divider`,
    /// over the editor and the side pane (ADR 0037), stopping just short of
    /// the window's edges (ADR 0042).
    private var separator: some View {
        Hairline(color: PaneStyle.divider, widthFraction: PaneStyle.windowSeparatorFraction)
            .allowsHitTesting(false)
    }

    /// The tabs' full width, measured, which the scroll view grows to.
    @State private var tabsWidth: CGFloat = 0

    /// Space between tabs.
    private static let tabSpacing: CGFloat = 12

    /// The tabs, scrolling sideways when they don't fit.
    private var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Self.tabSpacing) {
                ForEach(editor.tabs) { buffer in
                    EditorTab(buffer: buffer, isSelected: buffer.id == editor.selectedID,
                              select: { editor.select(buffer) },
                              keep: { buffer.isPreview = false },
                              close: { editor.requestClose(buffer) })
                        .draggable(buffer.id.uuidString)
                        .dropDestination(for: String.self) { items, _ in
                            guard let id = items.first.flatMap(UUID.init(uuidString:)) else { return false }
                            editor.move(id, before: buffer.id)
                            return true
                        }
                }
            }
            .frame(maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tabsWidth = $0 }
        }
        // Bounce (and so any sideways movement) only once the tabs overflow;
        // the modifier's default axis is vertical, which left this one free.
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .frame(maxWidth: tabsWidth, alignment: .leading)
    }
}

/// One editor tab: the file's type icon, name and close button. The
/// selected tab is underlined in `PaneStyle.tabHighlight` along the line
/// under the tab bar; the others are plain text (ADR 0035). Preview
/// tabs are italic; a coloured dot in place of the close button marks
/// unsaved changes and turns back into it under the pointer.
private struct EditorTab: View {
    let buffer: Buffer
    let isSelected: Bool
    let select: () -> Void
    let keep: () -> Void
    let close: () -> Void

    /// Whether the pointer is on the close button.
    @State private var hoveringClose = false

    private static let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)

    var body: some View {
        HStack(spacing: 5) {
            FileIconView(name: buffer.name, size: FileIcon.size - 1)
            Text(buffer.name)
                .italic(buffer.isPreview)
                .lineLimit(1)
                .foregroundStyle(isSelected ? .primary : .secondary)
            closeButton
        }
        .font(PaneStyle.chromeFont(size: TabBar.itemFontSize))
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .frame(height: TabBar.itemHeight)
        .contentShape(Self.shape)
        .modifier(TabUnderline(isSelected: isSelected))
        .onTapGesture(count: 2, perform: keep)
        .onTapGesture(perform: select)
        .help(buffer.path)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }

    /// The close button, always shown; a dot in the underline's colour
    /// while there are unsaved changes. Only the pointer on the button
    /// itself brings the cross back, so a tab that was just clicked keeps
    /// its dot (ADR 0037).
    private var closeButton: some View {
        Button(action: close) {
            Group {
                if buffer.isDirty && !hoveringClose {
                    Circle().fill(PaneStyle.tabHighlight).frame(width: 8, height: 8)
                } else {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                }
            }
            .frame(width: 14, height: 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .onHover { hoveringClose = $0 }
        .help(buffer.isDirty ? "Unsaved changes. Close Tab" : "Close Tab")
        .accessibilityLabel(buffer.isDirty ? "Close \(buffer.name), unsaved changes" : "Close \(buffer.name)")
    }
}

/// Stretches a tab to the tab bar's full height and, while it is the
/// selected one, draws its one-point underline at the bottom, where it
/// lies over the line under the tab bar as a coloured stretch of it.
private struct TabUnderline: ViewModifier {
    let isSelected: Bool

    func body(content: Content) -> some View {
        content
            .frame(maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                if isSelected {
                    PaneStyle.tabHighlight.frame(height: 1)
                }
            }
    }
}
