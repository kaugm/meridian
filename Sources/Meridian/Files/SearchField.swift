import SwiftUI

/// The search control at the right end of the editor's title bar (ADR
/// 0015): one magnifying glass that expands into one field, which searches
/// either file names or the text in the files.
///
/// Closed, it is the glass alone. Open, it fills the title bar beside the
/// editor's tabs, which show only their icons meanwhile, and shows the query, a Files | Text
/// scope switch, and in the Text scope the case and regular-expression
/// toggles. Files filters the Explorer's tree as before; Text lists
/// matching lines in the tree's place. In either scope a word like `.tf`
/// narrows the search to that file type (`FileTypeQuery`, ADR 0023). Either way typing brings the
/// Explorer up in the side pane, where the results are. Command-F and
/// Shift-Command-F open it on Text, Command-P on Files, the glass in the
/// scope it last used,
/// and Tab in the field flips the scope (the query stays). The x or Escape
/// clears and closes it; Down moves into the tree's results. Focus leaving
/// an empty field closes it too.
///
/// In the Text scope a chevron at the field's left (or Option-Command-F)
/// opens a replace row under it (ADR 0027): the field grows down into a
/// two-row panel floating over the top of the editor, the query above and
/// the replacement below.
struct SearchField: View {
    let project: ProjectModel
    let app: AppModel

    var body: some View {
        if project.files.isSearchOpen {
            OpenSearchField(project: project, files: project.files)
                .transition(.opacity)
        } else {
            ActionButton(MeridianCommands.search, ActionContext(app: app, project: project),
                         iconSize: TitleBar.iconSize)
                .buttonStyle(.borderless)
                .foregroundStyle(TitleBar.iconColor)
        }
    }
}

/// The expanded field, and the replace row hanging under it.
private struct OpenSearchField: View {
    let project: ProjectModel
    @Bindable var files: FilesStore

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

    var body: some View {
        queryRow
            .frame(minWidth: Self.minWidth, maxWidth: .infinity)
            .frame(height: Self.rowHeight)
            .background(Self.fill, in: Self.shape(top: true, bottom: !files.showsReplace))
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
            .onChange(of: files.query) { showResults() }
            .onChange(of: files.searchScope) { showResults() }
    }

    /// The scopes on offer: State only in OpenTofu projects (ADR 0028).
    private var scopes: [FilesStore.SearchScope] {
        project.tofu.hasConfiguration ? FilesStore.SearchScope.allCases : [.files, .text]
    }

    private var placeholder: String {
        switch files.searchScope {
        case .files: "Search files or types"
        case .text: "Search text"
        case .state: "Search state: address, type or attr=value"
        }
    }

    /// The query, the scope switch, the Text options and the close button.
    private var queryRow: some View {
        HStack(spacing: 6) {
            if files.searchScope == .text {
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
            Image(systemName: "magnifyingglass")
                .foregroundStyle(TitleBar.iconColor)
                .frame(width: Self.iconWidth)
            TextField(placeholder, text: $files.query)
                .textFieldStyle(.plain)
                .font(PaneStyle.chromeFont(size: TitleBar.itemFontSize))
                .focused($focus, equals: .query)
                .onKeyPress(.escape) {
                    files.closeSearch()
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    guard files.searchScope == .files else { return .ignored }
                    files.focusTree()
                    return .handled
                }
                .onKeyPress(.tab) {
                    let scopes = scopes
                    let next = ((scopes.firstIndex(of: files.searchScope) ?? -1) + 1) % scopes.count
                    files.searchScope = scopes[next]
                    return .handled
                }
            if files.isIndexing || files.isSearchingText
                || (files.searchScope == .state && project.tofu.search?.isLoading == true) {
                ProgressView().controlSize(.mini)
            }
            ScopeSwitch(scope: $files.searchScope, scopes: scopes)
            if files.searchScope == .text {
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

    /// The results are in the Explorer, so it comes up once there is a query.
    private func showResults() {
        // The State scope's search belongs to the OpenTofu store; an empty
        // query (another scope) clears it.
        project.tofu.searchStates(files.searchScope == .state ? files.query : "")
        let state = project.state
        if !files.query.isEmpty && (state.sidebarMode != .files || !state.sidebarVisible) {
            project.show(.files)
        }
    }
}

/// "Files | Text": the selected scope sits on the selected-tab wash, as the
/// side pane's title row marks what it shows.
private struct ScopeSwitch: View {
    @Binding var scope: FilesStore.SearchScope
    let scopes: [FilesStore.SearchScope]

    private static let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)

    var body: some View {
        HStack(spacing: 0) {
            ForEach(scopes, id: \.self) { option in
                Button {
                    scope = option
                } label: {
                    Text(option.title)
                        .foregroundStyle(scope == option ? .primary : .secondary)
                        .padding(.horizontal, 5)
                        .frame(height: 19)
                        .background(Self.shape.fill(scope == option ? PaneStyle.selectedTab : .clear))
                        .contentShape(Self.shape)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(scope == option ? .isSelected : [])
            }
        }
        .help(scopes.contains(.state)
              ? "Search file names, the text in files, or OpenTofu state resources (⇥ switches)"
              : "Search file names or the text in files (⇥ switches)")
    }
}

/// A Text scope option: an icon that shows the accent while on.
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
