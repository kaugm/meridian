import AppKit
import MeridianCore
import SwiftUI

/// How every feature shows a command that failed: a one-line summary, the
/// tool's own output (usually stderr) behind a disclosure, and Copy, so the
/// user can paste the error into a terminal search or an issue.
///
/// The details matter because tools explain themselves on stderr ("not a git
/// repository", "No valid credential sources found"); hiding them would
/// leave the summary's exit code as the only clue.
struct CommandFailureView: View {
    let error: ExecError
    /// Shows a Try Again button when set.
    var retry: (() -> Void)?

    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(error.summary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            } icon: {
                Image(systemName: "exclamationmark.octagon.fill")
                    .foregroundStyle(.red)
            }
            .font(.callout.weight(.medium))

            if !error.details.isEmpty {
                DisclosureGroup("Details", isExpanded: $expanded) {
                    ScrollView {
                        Text(error.details)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(6)
                    }
                    .frame(maxHeight: 160)
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 6))
                }
                .font(.callout)
            }

            HStack {
                Button("Copy", systemImage: "doc.on.doc") { copy() }
                if let retry {
                    Button("Try Again", action: retry)
                }
            }
            .controlSize(.small)
        }
    }

    /// Copies the summary, the command and the details as plain text.
    private func copy() {
        var text = error.summary
        if case .failed(let result) = error { text += "\n$ " + result.displayCommand }
        if !error.details.isEmpty { text += "\n\n" + error.details }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// The empty state for a feature whose tool isn't installed (or isn't on the
/// search path): what is missing, how to install it, and where Meridian
/// looked. A missing tool is a setup step, not an error, so this replaces the
/// feature's view rather than raising an alert.
struct ToolMissingView: View {
    let tool: Tool
    let app: AppModel

    var body: some View {
        ContentUnavailableView {
            Label("\(tool.displayName) Not Found", systemImage: "wrench.and.screwdriver")
        } description: {
            Text("Meridian couldn’t find **\(tool.name)** on your PATH. \(tool.installHint)")
        } actions: {
            Button("Check Again") {
                Task {
                    await Exec.shared.reloadSearchPath()
                    await app.tools.refresh(tool)
                }
            }
            SettingsLink { Text("Set a Path in Settings…") }
                .buttonStyle(.link)
        }
    }
}
