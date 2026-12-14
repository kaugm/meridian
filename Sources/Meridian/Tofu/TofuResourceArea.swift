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
            Hairline(color: PaneStyle.divider)
            facts
            Hairline(color: PaneStyle.divider)
            if let text = detail.text {
                ScrollView([.vertical, .horizontal]) {
                    Text(text)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if let error = detail.textError {
                CommandFailureView(error: error).padding(16).frame(maxHeight: .infinity, alignment: .top)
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
        .padding(.horizontal, 12)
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
        .padding(.horizontal, 12)
        .frame(height: 24)
    }
}

// MARK: - State search results

/// The title bar search's State scope (ADR 0028), in the tree's place like
/// Text results: resources matching the query in every root's state,
/// grouped by root and workspace. Clicking one shows it in the editor area.
struct StateSearchResults: View {
    let tofu: TofuStore

    var body: some View {
        if let result = tofu.search {
            if result.groups.isEmpty {
                ContentUnavailableView(result.isLoading ? "Searching…" : "No Matches", systemImage: "cube")
            } else {
                list(result)
            }
        } else if tofu.hasFoundRoots && tofu.roots.isEmpty {
            ContentUnavailableView("No Root Modules", systemImage: "cube")
        } else {
            ContentUnavailableView("Searching…", systemImage: "cube")
        }
    }

    private func list(_ result: TofuStateSearchResult) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text(summary(result))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                ForEach(result.groups) { group in
                    GroupHeader(group: group)
                    if let state = group.state {
                        ForEach(group.matches, id: \.resource) { match in
                            ResultRow(resource: state.resources[match.resource], ranges: match.ranges) {
                                tofu.showResource(state.resources[match.resource], in: group.root)
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 8)
        }
    }

    private func summary(_ result: TofuStateSearchResult) -> String {
        let count = result.matchCount
        let roots = result.groups.filter { !$0.matches.isEmpty }.count
        let text = "\(count) \(count == 1 ? "resource" : "resources") in \(roots) \(roots == 1 ? "root" : "roots")"
        return result.isLoading ? text + ", still loading" : text
    }
}

/// A root in the results: its name, the workspace, and the count or why
/// there is none (loading, failed, init needed).
private struct GroupHeader: View {
    let group: TofuStateSearchResult.Group

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "folder").foregroundStyle(.secondary)
            Text(group.root.displayName).lineLimit(1).truncationMode(.head)
            Text(group.workspace).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 4)
            if let note = group.note {
                Text(note).foregroundStyle(.tertiary).lineLimit(1)
            } else {
                Text("\(group.matches.count)").foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .font(PaneStyle.chromeFont(size: 11.5))
        .padding(.horizontal, 12)
        .frame(height: 24)
    }
}

/// One resource: its icon and address, the matches highlighted.
private struct ResultRow: View {
    let resource: TofuStateResource
    let ranges: [Range<Int>]
    let open: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 6) {
                Image(systemName: TofuResourceSymbol.symbol(for: resource.parts.type))
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                Text(highlighted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .font(PaneStyle.chromeFont(size: 11))
            .padding(.leading, 18)
            .padding(.trailing, 12)
            .frame(height: 22)
            .background(hovering ? PaneStyle.hover : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(resource.address)
    }

    private var highlighted: AttributedString {
        var text = AttributedString(resource.address)
        let utf16 = resource.address.utf16
        for range in ranges {
            guard let lower = utf16.index(utf16.startIndex, offsetBy: range.lowerBound, limitedBy: utf16.endIndex),
                  let upper = utf16.index(utf16.startIndex, offsetBy: range.upperBound, limitedBy: utf16.endIndex),
                  let start = AttributedString.Index(lower, within: text),
                  let end = AttributedString.Index(upper, within: text) else { continue }
            text[start..<end].backgroundColor = PaneStyle.accent.opacity(0.3)
        }
        return text
    }
}
