import SwiftUI
import MeridianCore

/// The window for one project folder. In Phase 00 it is a placeholder that
/// shows the folder; Phase 01 replaces the body with the sidebar, editor area
/// and bottom panel.
struct ProjectWindow: View {
    let ref: ProjectRef?
    let model: AppModel

    var body: some View {
        Group {
            if let ref {
                if ProjectRef.isDirectory(ref.path) {
                    placeholder(for: ref)
                } else {
                    ContentUnavailableView(
                        "Folder Not Found",
                        systemImage: "questionmark.folder",
                        description: Text(ref.displayPath)
                    )
                }
            } else {
                ContentUnavailableView("No Folder", systemImage: "folder")
            }
        }
        .frame(minWidth: 640, minHeight: 400)
        .navigationTitle(ref?.name ?? "Meridian")
        .navigationSubtitle(ref?.displayPath ?? "")
        .onAppear { if let ref { model.projectWindowAppeared(ref) } }
        .onDisappear { if let ref { model.projectWindowDisappeared(ref) } }
    }

    private func placeholder(for ref: ProjectRef) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "folder")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(.secondary)
            Text(ref.name)
                .font(.largeTitle.weight(.semibold))
            Text(ref.path)
                .font(.body.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            if ref.instance > 0 {
                Text("Window \(ref.instance + 1)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
