import MeridianCore
import SwiftUI

/// The command palette at the right end of the editor's title bar (ADR
/// 0015, 0032): one caret button (‹) that expands into one field, whose
/// first character picks what it does (`PaletteMode`).
///
/// Closed, it is the caret button alone. Open, it fills the title bar beside the
/// editor's tabs, which show only their icons meanwhile. With no prefix it
/// searches the text in the files, with the case and regular-expression
/// toggles, and lists matching lines in the Explorer; `/` filters the tree
/// by name (or path); `%` with a resource searches the OpenTofu state. A
/// word like `.tf` narrows a file or text search to that type
/// (`FileTypeQuery`, ADR 0023). The other prefixes (`>` commands, `#` git,
/// `:` line, `$` terminal, `~` settings, `%` with a tofu command) list what
/// they would run under the field (`CommandPalette`); Up and Down choose,
/// Return runs, Tab fills in an example. Empty, the list shows the
/// prefixes. Shift-Command-P opens it on `>`, Command-P on `/`, Command-F
/// and Shift-Command-F on text, the caret button as it was left. The x or Escape
/// clears and closes it; so does running a row, and focus leaving an
/// empty field.
///
/// Searching text, a chevron at the field's left (or Option-Command-F)
/// opens a replace row under it (ADR 0027): the field grows down into a
/// two-row panel floating over the top of the editor, the query above and
/// the replacement below.
struct SearchField: View {
    let project: ProjectModel
    let app: AppModel

    var body: some View {
        if project.files.isSearchOpen {
            OpenSearchField(project: project, app: app, files: project.files)
                .transition(.opacity)
        } else {
            // The caret at 11 points: at the full 18 it stood taller than
            // the panel button's glyph beside it and looked out of place.
            ActionButton(MeridianCommands.search, ActionContext(app: app, project: project),
                         iconSize: TitleBar.iconSize, iconScale: 0.6)
                .buttonStyle(.borderless)
                .foregroundStyle(TitleBar.iconColor)
        }
    }
}

/// The expanded field, and the replace row or the palette's list hanging
/// under it.
private struct OpenSearchField: View {
    let project: ProjectModel
    let app: AppModel
    @Bindable var files: FilesStore
    @Environment(\.openSettings) private var openSettings
    /// The chosen row of the palette's list.
    @State private var selectedItem = 0

    /// The two text fields; focus leaving both while the query is empty
    /// closes the search.
    private enum Field {
        case query
        case replace
    }

    @FocusState private var focus: Field?

    /// The narrowest the field gets. It otherwise fills the title bar
    /// beside the editor's tabs, which shrink to their icons while it is
    /// open (ADR 0019).
    static let minWidth: CGFloat = 260
    /// Each row's height; the replace row hangs this far below the query.
    static let rowHeight: CGFloat = TitleBar.itemHeight + 2
    private static let cornerRadius: CGFloat = 6
    /// The chevron's and the row icons' widths, fixed so the two rows'
    /// text fields start at the same x.
    private static let chevronWidth: CGFloat = 10
    private static let iconWidth: CGFloat = 16

    /// The palette's rows for the current text; none while the replace row
    /// shows.
    private var items: [PaletteItem] {
        guard !files.showsReplace else { return [] }
        return CommandPalette.items(for: files.palette, project: project, app: app,
                                    openSettings: { openSettings() })
    }

    var body: some View {
        let items = items
        let hangsBelow = files.showsReplace || !items.isEmpty
        return queryRow(items)
            .frame(minWidth: Self.minWidth, maxWidth: .infinity)
            .frame(height: Self.rowHeight)
            .background(Self.fill, in: Self.shape(top: true, bottom: !hangsBelow))
            // Drawn over the editor below the title bar; the title bar sits
            // above the editor (zIndex) so the row is visible and clickable.
            .overlay(alignment: .top) {
                if files.showsReplace {
                    replaceRow
                        .frame(height: Self.rowHeight)
                        .background {
                            Self.shape(top: false, bottom: true)
                                .fill(PaneStyle.background)
                                .overlay(Self.shape(top: false, bottom: true).fill(Self.fill))
                                .shadow(color: .black.opacity(0.18), radius: 5, y: 4)
                        }
                        .overlay(alignment: .top) {
                            PaneStyle.divider.frame(height: 1).padding(.horizontal, 8)
                        }
                        .offset(y: Self.rowHeight)
                        .transition(.opacity)
                } else if !items.isEmpty {
                    PaletteList(items: items, selected: min(selectedItem, items.count - 1), activate: activate)
                        .background {
                            Self.shape(top: false, bottom: true)
                                .fill(PaneStyle.background)
                                .overlay(Self.shape(top: false, bottom: true).fill(Self.fill))
                                .shadow(color: .black.opacity(0.18), radius: 5, y: 4)
                        }
                        .overlay(alignment: .top) {
                            PaneStyle.divider.frame(height: 1).padding(.horizontal, 8)
                        }
                        .offset(y: Self.rowHeight)
                }
            }
            .animation(.easeOut(duration: 0.12), value: files.showsReplace)
            // The field is created by the request that opens it, so focus on
            // appearing as well as on later requests.
            .task { focus = files.showsReplace && !files.query.isEmpty ? .replace : .query }
            .onChange(of: files.searchFocusRequest) { focus = .query }
            .onChange(of: files.replaceFocusRequest) {
                // The row may be appearing in this same update; focus once
                // its field exists.
                Task { @MainActor in focus = .replace }
            }
            .onChange(of: focus) { _, field in
                if field == nil && files.query.isEmpty { files.closeSearch() }
            }
            .onChange(of: files.query) {
                selectedItem = 0
                showResults()
            }
    }

    /// The query, the text search's options and the close button.
    private func queryRow(_ items: [PaletteItem]) -> some View {
        let mode = files.paletteMode
        let icon = CommandPalette.icon(for: mode)
        return HStack(spacing: 6) {
            if mode == .text {
                Button {
                    files.toggleReplace()
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(files.showsReplace ? 90 : 0))
                        .frame(width: Self.chevronWidth)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(files.showsReplace ? "Hide Replace (⌥⌘F)" : "Show Replace (⌥⌘F)")
                .accessibilityLabel("Replace")
                .accessibilityAddTraits(files.showsReplace ? .isSelected : [])
            }
            Group {
                if let glyph = icon.glyph {
                    glyph.icon(size: 13)
                } else if let symbol = icon.systemImage {
                    Image(systemName: symbol)
                }
            }
            .foregroundStyle(TitleBar.iconColor)
            .frame(width: Self.iconWidth)
            .help(mode.title)
            TextField(PaletteMode.text.placeholder, text: $files.query)
                .textFieldStyle(.plain)
                .font(PaneStyle.chromeFont(size: TitleBar.itemFontSize))
                .focused($focus, equals: .query)
                .onSubmit { submit(items) }
                .onKeyPress(.escape) {
                    files.closeSearch()
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    if !items.isEmpty {
                        selectedItem = min(min(selectedItem, items.count - 1) + 1, items.count - 1)
                        return .handled
                    }
                    guard mode == .files else { return .ignored }
                    files.focusTree()
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    guard !items.isEmpty else { return .ignored }
                    selectedItem = max(min(selectedItem, items.count - 1) - 1, 0)
                    return .handled
                }
                .onKeyPress(.tab) {
                    // Fills in the chosen example or prefix; Tab never
                    // leaves the field, which would close an empty one.
                    if let item = items[safe: min(selectedItem, items.count - 1)],
                       case .complete(let text) = item.effect {
                        files.query = text
                    }
                    return .handled
                }
            if files.isIndexing || files.isSearchingText
                || (CommandPalette.stateQuery(files.palette) != nil && project.tofu.search?.isLoading == true) {
                ProgressView().controlSize(.mini)
            }
            if mode == .text {
                OptionToggle(symbol: "textformat", label: "Match Case", isOn: $files.caseSensitive)
                OptionToggle(symbol: "chevron.left.forwardslash.chevron.right", label: "Regular Expression",
                             isOn: $files.useRegex)
            }
            Button {
                files.closeSearch()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Close Search (⎋)")
        }
        .font(PaneStyle.chromeFont(size: TitleBar.itemFontSize - 0.5))
        .padding(.leading, 8)
        .padding(.trailing, 6)
    }

    /// The replacement and Replace All, lined up under the query. Return
    /// replaces all (after asking); Escape hides the row.
    private var replaceRow: some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: Self.chevronWidth, height: 1)
            Image(systemName: "arrow.2.squarepath")
                .foregroundStyle(TitleBar.iconColor)
                .frame(width: Self.iconWidth)
            TextField(files.useRegex ? "Replace ($1 for a group)" : "Replace", text: $files.replacement)
                .textFieldStyle(.plain)
                .font(PaneStyle.chromeFont(size: TitleBar.itemFontSize))
                .focused($focus, equals: .replace)
                .onSubmit { project.replace(.all) }
                .onKeyPress(.escape) {
                    files.toggleReplace()
                    return .handled
                }
            Button("Replace All") {
                project.replace(.all)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(project.canReplace ? AnyShapeStyle(PaneStyle.accent) : AnyShapeStyle(.tertiary))
            .disabled(!project.canReplace)
            .help("Replace every match in the project (↩)")
        }
        .font(PaneStyle.chromeFont(size: TitleBar.itemFontSize - 0.5))
        .padding(.leading, 8)
        .padding(.trailing, 8)
    }

    /// The field's wash, on the title bar's background.
    private static let fill = AnyShapeStyle(.quaternary.opacity(0.6))

    /// A row's outline: rounded at the top, the bottom, or both, so the two
    /// rows join into one panel.
    private static func shape(top: Bool, bottom: Bool) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: top ? cornerRadius : 0,
                               bottomLeadingRadius: bottom ? cornerRadius : 0,
                               bottomTrailingRadius: bottom ? cornerRadius : 0,
                               topTrailingRadius: top ? cornerRadius : 0,
                               style: .continuous)
    }

    /// The searches' results are in the Explorer, so it comes up once
    /// there is something to find.
    private func showResults() {
        let input = files.palette
        // The state search belongs to the OpenTofu store; an empty query
        // (any other text) clears it.
        project.tofu.searchStates(CommandPalette.stateQuery(input) ?? "")
        let state = project.state
        if CommandPalette.showsExplorerResults(input) && (state.sidebarMode != .files || !state.sidebarVisible) {
            project.show(.files)
        }
    }

    /// Return: runs the chosen row, or for a search opens its first result.
    private func submit(_ items: [PaletteItem]) {
        if let item = items[safe: min(selectedItem, items.count - 1)] {
            activate(item)
        } else if CommandPalette.submitSearch(files.palette, project: project) {
            files.closeSearch()
        }
    }

    /// Runs a row (closing the palette first, so what it shows or focuses
    /// isn't covered), or fills in its text.
    private func activate(_ item: PaletteItem) {
        switch item.effect {
        case .run(let perform):
            files.closeSearch()
            perform()
        case .complete(let text):
            files.query = text
            focus = .query
        case .note:
            NSSound.beep()
        }
    }
}

/// The palette's rows under the field: icon, title (matched characters
/// highlighted), detail, and a shortcut or prefix at the right. Up to nine
/// show; more scroll, keeping the chosen row in view.
private struct PaletteList: View {
    let items: [PaletteItem]
    let selected: Int
    let activate: (PaletteItem) -> Void

    private static let rowHeight: CGFloat = 26
    private static let visibleRows = 9

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        PaletteRow(item: item, isSelected: index == selected)
                            .frame(height: Self.rowHeight)
                            .contentShape(Rectangle())
                            .onTapGesture { activate(item) }
                            .id(index)
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: CGFloat(min(items.count, Self.visibleRows)) * Self.rowHeight + 8)
            .onChange(of: selected) { proxy.scrollTo(selected) }
        }
    }
}

/// One palette row.
private struct PaletteRow: View {
    let item: PaletteItem
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 7) {
            Group {
                if let glyph = item.glyph {
                    glyph.icon(size: 12)
                } else if let symbol = item.systemImage {
                    Image(systemName: symbol)
                }
            }
            .foregroundStyle(.secondary)
            .frame(width: 16)
            title
                .foregroundStyle(item.isActionable ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .lineLimit(1)
                .layoutPriority(1)
            if item.isChecked {
                Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            if let detail = item.detail {
                Text(detail).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 6)
            if let trailing = item.trailing {
                Text(trailing).foregroundStyle(.secondary)
            }
        }
        .font(PaneStyle.chromeFont(size: TitleBar.itemFontSize - 0.5))
        .padding(.horizontal, 8)
        .frame(maxHeight: .infinity)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(PaneStyle.selectedTab)
            }
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The title with the matched characters in the accent colour.
    private var title: Text {
        guard !item.highlights.isEmpty else { return Text(item.title) }
        var text = AttributedString()
        let marked = Set(item.highlights)
        for (offset, character) in item.title.enumerated() {
            var piece = AttributedString(String(character))
            if marked.contains(offset) { piece.foregroundColor = PaneStyle.accent }
            text += piece
        }
        return Text(text)
    }
}

extension Array {
    /// The element at `index`, or nil when it is out of range.
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

/// A text search option: an icon that shows the accent while on.
private struct OptionToggle: View {
    let symbol: String
    let label: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            Image(systemName: symbol)
                .resizable()
                .scaledToFit()
                .frame(width: 11, height: 11)
                .foregroundStyle(isOn ? AnyShapeStyle(PaneStyle.accent) : AnyShapeStyle(.secondary))
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
