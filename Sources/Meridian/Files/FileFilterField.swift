import SwiftUI

/// The filter field: typing filters the Files tree in the side pane.
///
/// It is hidden behind the magnifying glass at the right of the Explorer's
/// title row and, when opened, takes over that row (`PaneHeader`). Typing brings
/// the Files pane up if another mode is showing, since the results appear
/// there. View › Filter Files (Shift-Command-O) opens and focuses it; the
/// x or Escape clears and closes it; Down moves into the results. Focus
/// leaving an empty field closes it too, while a field with a filter in it
/// stays open so the tree's filter remains in sight.
struct FileFilterField: View {
    let project: ProjectModel
    @Bindable var files: FilesStore

    @FocusState private var focused: Bool

    init(project: ProjectModel) {
        self.project = project
        self.files = project.files
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Filter Files", text: $files.query)
                .textFieldStyle(.plain)
                .focused($focused)
                .onKeyPress(.escape) {
                    files.closeFilter()
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    files.focusTree()
                    return .handled
                }
            if files.isIndexing {
                ProgressView().controlSize(.mini)
            }
            Button {
                files.closeFilter()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Close Filter (⎋)")
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 6))
        // The field is created by the request that opens it, so focus on
        // appearing as well as on later requests.
        .task { focused = true }
        .onChange(of: files.filterFocusRequest) { focused = true }
        .onChange(of: focused) { _, isFocused in
            if !isFocused && files.query.isEmpty { files.closeFilter() }
        }
        .onChange(of: files.query) { _, query in
            let state = project.state
            if !query.isEmpty && (state.sidebarMode != .files || !state.sidebarVisible) {
                project.show(.files)
            }
        }
    }
}
