import MeridianCore
import MeridianTofu
import SwiftUI

/// The fmt preview in the editor area (Phase 11): the files `tofu fmt`
/// would change, listed on the left, and the chosen one's change in the
/// inline diff view, exactly as `tofu fmt -check -diff` reports it.
/// Apply Formatting asks first (Cancel is the default), then runs
/// `tofu fmt -recursive` and checks again, so what was previewed is what
/// changes.
struct TofuFmtArea: View {
    let preview: TofuFmtPreview
    let tofu: TofuStore
    let settings: AppSettings

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline(color: PaneStyle.divider)
            content
        }
        .background(PaneStyle.background)
    }

    private var header: some View {
        HStack(spacing: 10) {
            ModeGlyph.tofu.icon(size: 12).foregroundStyle(.secondary)
            Text("Format").font(PaneStyle.chromeFont(size: 12))
            Text(preview.root.displayName)
                .font(PaneStyle.chromeFont(size: 11))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 8)
            if preview.isLoading { ProgressView().controlSize(.small) }
            Button { preview.step(-1) } label: { Image(systemName: "chevron.up") }
                .help("Previous Change")
                .disabled(preview.diff == nil)
            Button { preview.step(1) } label: { Image(systemName: "chevron.down") }
                .help("Next Change")
                .disabled(preview.diff == nil)
            Button { tofu.refresh(preview) } label: { Image(systemName: "arrow.clockwise") }
                .help("Check Again")
                .disabled(preview.isLoading)
            Button("Apply Formatting…") { tofu.confirmFormatting(preview) }
                .disabled(preview.files.isEmpty || preview.isLoading)
                .help("Run tofu fmt -recursive in \(preview.root.displayName)")
            Button { tofu.closeFmtPreview() } label: { Image(systemName: "xmark") }
                .help("Close")
                .keyboardShortcut(.cancelAction)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .frame(height: 30)
    }

    @ViewBuilder private var content: some View {
        if let error = preview.error {
            CommandFailureView(error: error) { tofu.refresh(preview) }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if preview.isLoading && preview.files.isEmpty {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if preview.files.isEmpty {
            ContentUnavailableView {
                Label("Formatted", systemImage: "checkmark.circle")
            } description: {
                Text(preview.formattedCount.map {
                    "tofu fmt rewrote \($0) \($0 == 1 ? "file" : "files"); every file in \(preview.root.displayName) is formatted."
                } ?? "Every file in \(preview.root.displayName) is formatted.")
            }
        } else {
            HStack(spacing: 0) {
                files.frame(width: 240)
                Rectangle().fill(PaneStyle.divider).frame(width: 1)
                DiffTextRepresentable(file: preview.diff, font: settings.editorFont, step: preview.stepRequest)
            }
        }
    }

    private var files: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("\(preview.files.count) \(preview.files.count == 1 ? "file needs" : "files need") formatting")
                    .font(PaneStyle.chromeFont(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .frame(height: 26)
                ForEach(preview.files) { file in
                    Button { preview.selectedPath = file.path } label: {
                        HStack(spacing: 6) {
                            FileIconView(name: (file.path as NSString).lastPathComponent, size: 14)
                            Text(file.path).lineLimit(1).truncationMode(.head)
                            Spacer(minLength: 0)
                        }
                        .font(PaneStyle.chromeFont(size: 11.5))
                        .padding(.horizontal, 12)
                        .frame(height: 22)
                        .background(file.path == preview.selectedPath
                                    ? RoundedRectangle(cornerRadius: 3).fill(PaneStyle.selectedTab).padding(.horizontal, 4)
                                    : nil)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(file.path)
                }
            }
        }
    }
}
