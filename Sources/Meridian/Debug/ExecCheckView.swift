import MeridianCore
import SwiftUI

/// The outcome of Debug › Run git --version, with the search path it used.
struct ExecCheck {
    enum State {
        case running
        case succeeded(ExecResult)
        case failed(ExecError)
    }

    let state: State
    let searchPath: [String]
}

/// Shows `AppModel.execCheck`. It exists to prove, from a Finder-launched
/// bundle, that `Exec` finds tools through the captured login-shell `PATH`
/// rather than launchd's minimal one (Phase 01 acceptance).
struct ExecCheckView: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch model.execCheck?.state {
            case nil:
                Text("Choose Debug › Run git --version.")
                    .foregroundStyle(.secondary)
            case .running:
                ProgressView("Running git --version…")
            case .succeeded(let result):
                Label(result.output.trimmingCharacters(in: .whitespacesAndNewlines), systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .symbolRenderingMode(.multicolor)
                LabeledContent("Executable", value: result.command.first ?? "")
                LabeledContent("Took", value: result.duration.formatted(.units(allowed: [.milliseconds])))
            case .failed(let error):
                CommandFailureView(error: error) { model.runExecCheck() }
            }

            if let searchPath = model.execCheck?.searchPath, !searchPath.isEmpty {
                GroupBox("Search path") {
                    Text(searchPath.joined(separator: "\n"))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(20)
        .frame(width: 460, alignment: .topLeading)
    }
}
