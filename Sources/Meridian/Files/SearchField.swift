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
/// Explorer up in the side pane, where the results are. Command-P opens it
/// on Files, Shift-Command-F on Text, and Tab in the field flips the scope
/// (the query stays). The x or Escape clears and closes it; Down moves into
/// the tree's results. Focus leaving an empty field closes it too.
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

/// The expanded field.
private struct OpenSearchField: View {
    let project: ProjectModel
    @Bindable var files: FilesStore

    @FocusState private var focused: Bool

    /// The narrowest the field gets. It otherwise fills the title bar
    /// beside the editor's tabs, which shrink to their icons while it is
    /// open (ADR 0019).
    static let minWidth: CGFloat = 260

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(TitleBar.iconColor)
            TextField(files.searchScope == .files ? "Search files or .tf" : "Search text", text: $files.query)
                .textFieldStyle(.plain)
                .font(PaneStyle.chromeFont(size: TitleBar.itemFontSize))
                .focused($focused)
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
                    files.searchScope = files.searchScope == .files ? .text : .files
                    return .handled
                }
            if files.isIndexing || files.isSearchingText {
                ProgressView().controlSize(.mini)
            }
            ScopeSwitch(scope: $files.searchScope)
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
        .frame(minWidth: Self.minWidth, maxWidth: .infinity)
        .frame(height: TitleBar.itemHeight + 2)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 6))
        // The field is created by the request that opens it, so focus on
        // appearing as well as on later requests.
        .task { focused = true }
        .onChange(of: files.searchFocusRequest) { focused = true }
        .onChange(of: focused) { _, isFocused in
            if !isFocused && files.query.isEmpty { files.closeSearch() }
        }
        .onChange(of: files.query) { showResults() }
        .onChange(of: files.searchScope) { showResults() }
    }

    /// The results are in the Explorer, so it comes up once there is a query.
    private func showResults() {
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

    private static let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)

    var body: some View {
        HStack(spacing: 0) {
            ForEach(FilesStore.SearchScope.allCases, id: \.self) { option in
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
        .help("Search file names or the text in files (⇥ switches)")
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
