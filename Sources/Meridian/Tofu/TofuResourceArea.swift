import AppKit
import MeridianCore
import MeridianTofu
import SwiftUI

/// A state resource in the editor area, where a diff or a commit shows
/// (Phase 10): its address, workspace and provider, a link to its block
/// in the source, and its object in the JSON inspector, with sensitive
/// values masked until revealed one by one (ADR 0004). Choosing an editor
/// tab closes it, as it does a diff.
struct TofuResourceArea: View {
    let detail: TofuResourceDetail
    let tofu: TofuStore

    private var resource: TofuStateResource { detail.resource }

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline(color: PaneStyle.divider).editorInset()
            facts
            Hairline(color: PaneStyle.divider).editorInset()
            if let text = detail.text {
                ScrollView([.vertical, .horizontal]) {
                    Text(text)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(.vertical, 12)
                        .editorInset()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if let error = detail.textError {
                CommandFailureView(error: error)
                    .padding(.vertical, 16)
                    .editorInset()
                    .frame(maxHeight: .infinity, alignment: .top)
            } else if detail.inspector.document == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                JSONInspectorView(model: detail.inspector)
            }
        }
        .background(PaneStyle.background)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: TofuResourceSymbol.symbol(for: resource.parts.type)).foregroundStyle(.secondary)
            Text(resource.address)
                .font(PaneStyle.chromeFont(size: 12))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            Button { tofu.copy(resource.address) } label: { Image(systemName: "doc.on.doc") }
                .help("Copy Address")
            Button { tofu.copy(tofu.stateShowCommand(resource.address, in: detail.root)) } label: {
                Image(systemName: "terminal")
            }
            .help("Copy “tofu state show” Command")
            Button { tofu.openInTerminal(resource.address, in: detail.root) } label: {
                Image(systemName: "apple.terminal.on.rectangle")
            }
            .help("Open in Terminal: tofu state show")
            Button { tofu.closeDetail() } label: { Image(systemName: "xmark") }
                .help("Close Resource")
                .keyboardShortcut(.cancelAction)
        }
        .buttonStyle(.borderless)
        .editorInset()
        .frame(height: 30)
    }

    /// Root and workspace, type and provider, and where it is declared.
    private var facts: some View {
        HStack(spacing: 6) {
            Text(detail.root.displayName)
            Text("·")
            Text(detail.workspace)
                .foregroundStyle(tofu.viewed[detail.root.path] == detail.workspace
                                 ? AnyShapeStyle(PaneStyle.orange) : AnyShapeStyle(.secondary))
            Text("·")
            Text(resource.parts.mode == .data ? "data source \(resource.parts.type)" : resource.parts.type)
            if let provider = resource.providerName {
                Text("·")
                Text(provider.split(separator: "/").suffix(2).joined(separator: "/")).help(provider)
            }
            Spacer(minLength: 8)
            if let label = detail.sourceLabel {
                Button(label) { detail.openSource() }
                    .buttonStyle(.link)
                    .help("Show the \(resource.parts.mode == .data ? "data" : "resource") block")
            }
        }
        .lineLimit(1)
        .font(PaneStyle.chromeFont(size: 11))
        .foregroundStyle(.secondary)
        .editorInset()
        .frame(height: 24)
    }
}
