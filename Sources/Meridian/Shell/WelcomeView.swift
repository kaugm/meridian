import SwiftUI
import MeridianCore

/// The window shown when no project is open: an Open Folder button, the
/// recent folders and a reminder of `mrd`.
struct WelcomeView: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 96, height: 96)
                Text("Meridian")
                    .font(.largeTitle.weight(.semibold))
                Text("Version \(MeridianVersion.string)")
                    .foregroundStyle(.secondary)
                Button("Open Folder…") { model.showOpenPanel() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .padding(.top, 8)
                Text("Or run **mrd .** in a terminal")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(32)
            .frame(width: 300)

            Divider()

            recentList
                .frame(width: 320)
        }
        .frame(height: 380)
    }

    @ViewBuilder
    private var recentList: some View {
        if model.recents.paths.isEmpty {
            ContentUnavailableView("No Recent Folders", systemImage: "clock")
        } else {
            List(model.recents.paths, id: \.self) { path in
                Button { model.open(path: path) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(URL(fileURLWithPath: path).lastPathComponent)
                            .font(.headline)
                        Text(ProjectRef.abbreviate(path))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, 4)
            }
            .listStyle(.sidebar)
        }
    }
}
