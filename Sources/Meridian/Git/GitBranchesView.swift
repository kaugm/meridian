import AppKit
import MeridianCore
import MeridianGit
import SwiftUI

/// The Git pane's Branches view (Phase 07): a filter, then local branches
/// (the current one checked, each with its upstream and how far ahead or
/// behind it is) and remote branches by remote. Double-click or Return
/// switches; the context menu creates a branch from one, sets its
/// upstream or deletes it, with the guards in `GitStore`.
struct BranchesView: View {
    let git: GitStore
    @State private var filter = ""
    @State private var selection: String?
    @FocusState private var filterFocused: Bool
    @FocusState private var listFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease").foregroundStyle(.tertiary)
                TextField("Filter branches", text: $filter)
                    .textFieldStyle(.plain)
                    .focused($filterFocused)
                    .onSubmit { switchToFirstMatch() }
                if !filter.isEmpty {
                    Button { filter = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.tertiary)
                        .help("Clear Filter")
                }
            }
            .font(PaneStyle.chromeFont(size: 11.5))
            .padding(.horizontal, 12)
            .frame(height: 26)
            Hairline(color: PaneStyle.divider)
            list
        }
        .task(id: git.revision) { await git.loadBranches() }
        .onChange(of: git.wantsBranchFilterFocus, initial: true) {
            guard git.wantsBranchFilterFocus else { return }
            filterFocused = true
            git.wantsBranchFilterFocus = false
        }
    }

    private var matching: [GitBranch] {
        let text = filter.trimmingCharacters(in: .whitespaces).lowercased()
        guard !text.isEmpty else { return git.branches }
        return git.branches.filter { $0.name.lowercased().contains(text) }
    }

    /// Local branches first (current, then newest), then each remote's.
    private var groups: [(title: String, branches: [GitBranch])] {
        let branches = matching
        var groups: [(String, [GitBranch])] = []
        let local = branches.filter { !$0.isRemote }
        if !local.isEmpty {
            groups.append(("Local", local.filter(\.isCurrent) + local.filter { !$0.isCurrent }))
        }
        let remote = branches.filter(\.isRemote)
        let remotes = remote.map { String($0.name.prefix { $0 != "/" }) }
        let remoteNames = remotes.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        for name in remoteNames {
            groups.append((name, remote.filter { $0.name.hasPrefix(name + "/") }))
        }
        return groups
    }

    private var list: some View {
        let groups = groups
        let rows = groups.flatMap(\.branches)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                ForEach(groups, id: \.title) { group in
                    Section {
                        ForEach(group.branches) { branch in
                            BranchRow(git: git, branch: branch, isSelected: selection == branch.id)
                                .onTapGesture(count: 2) { Task { await git.switchTo(branch) } }
                                .simultaneousGesture(TapGesture().onEnded {
                                    selection = branch.id
                                    listFocused = true
                                })
                        }
                    } header: {
                        HStack {
                            Text(group.title.uppercased())
                                .font(PaneStyle.chromeFont(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(group.branches.count)")
                                .monospacedDigit()
                                .font(PaneStyle.chromeFont(size: 10.5))
                                .padding(.horizontal, 5)
                                .background(Capsule().fill(PaneStyle.selectedTab))
                        }
                        .padding(.leading, 12)
                        .padding(.trailing, 10)
                        .frame(height: 24)
                        .background(PaneStyle.background)
                    }
                }
                if rows.isEmpty {
                    Text(git.branches.isEmpty ? "No branches yet." : "No branches match.")
                        .foregroundStyle(.secondary)
                        .padding(12)
                }
            }
            .padding(.bottom, 8)
        }
        .focusable()
        .focused($listFocused)
        .focusEffectDisabled()
        .onKeyPress(.downArrow) { move(1, rows) }
        .onKeyPress(.upArrow) { move(-1, rows) }
        .onKeyPress(.return) {
            guard let branch = rows.first(where: { $0.id == selection }) else { return .ignored }
            Task { await git.switchTo(branch) }
            return .handled
        }
        .onKeyPress(keys: [.delete, .deleteForward]) { _ in
            guard let branch = rows.first(where: { $0.id == selection }), !branch.isRemote else { return .ignored }
            Task { await git.confirmDelete(branch) }
            return .handled
        }
        .font(PaneStyle.chromeFont(size: 12))
    }

    private func move(_ step: Int, _ rows: [GitBranch]) -> KeyPress.Result {
        guard !rows.isEmpty else { return .ignored }
        let index = rows.firstIndex { $0.id == selection }
        selection = rows[index.map { min(max($0 + step, 0), rows.count - 1) } ?? 0].id
        return .handled
    }

    /// Return in the filter switches to the only (or first) match.
    private func switchToFirstMatch() {
        guard let branch = groups.first?.branches.first(where: { !$0.isCurrent }) else { return }
        Task { await git.switchTo(branch) }
    }
}

/// One branch: a checkmark on the current one, its name, and on the right
/// its upstream state (↑ ↓, "upstream gone", "no upstream") or its age.
private struct BranchRow: View {
    let git: GitStore
    let branch: GitBranch
    let isSelected: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark")
                .font(.system(size: 9, weight: .bold))
                .opacity(branch.isCurrent ? 1 : 0)
                .frame(width: 10)
            Text(branch.isRemote ? branch.localName : branch.name)
                .lineLimit(1)
                .truncationMode(.middle)
                .fontWeight(branch.isCurrent ? .semibold : .regular)
            Spacer(minLength: 6)
            Text(detail)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .monospacedDigit()
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .frame(height: 22)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 4).fill(PaneStyle.selectedTab).padding(.horizontal, 4)
            } else if hovering {
                PaneStyle.hover
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(help)
        .popupContextMenu { menu }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(branch.name)\(branch.isCurrent ? ", current branch" : ""), \(detail)")
    }

    private var detail: String {
        if branch.isRemote { return GitPopups.relative(branch.date) }
        if branch.isGone { return "upstream gone" }
        guard let upstream = branch.upstream else { return "no upstream · " + GitPopups.relative(branch.date) }
        if branch.ahead > 0 || branch.behind > 0 { return "↑\(branch.ahead) ↓\(branch.behind) \(upstream)" }
        return upstream
    }

    private var help: String {
        "\(branch.name) at \(branch.shortHash): \(branch.subject)"
    }

    /// The row's right-click popup; the upstream choices sit under their
    /// own heading, where the menu had a submenu.
    private var menu: [StatusMenuSection] {
        let branch = branch
        let git = git
        var first: [StatusMenuItem] = []
        if !branch.isCurrent {
            first.append(StatusMenuItem(title: branch.isRemote ? "Check Out as \(branch.localName)" : "Switch to Branch") {
                Task { await git.switchTo(branch) }
            })
        }
        first.append(StatusMenuItem(title: "New Branch from Here…") { git.newBranch(from: branch.name, label: branch.name) })
        var sections = [StatusMenuSection(items: first)]
        if !branch.isRemote {
            let candidates = git.branches.filter { $0.isRemote && $0.localName == branch.name }
            var upstream = candidates.map { remote in
                StatusMenuItem(title: remote.name, isChecked: branch.upstream == remote.name, key: "upstream:" + remote.name) {
                    Task { await git.setUpstream(of: branch, to: remote.name) }
                }
            }
            upstream.append(StatusMenuItem(title: "Other…", key: "upstream-other") { git.promptUpstream(for: branch) })
            if branch.upstream != nil {
                upstream.append(StatusMenuItem(title: "Unset Upstream") { Task { await git.setUpstream(of: branch, to: nil) } })
            }
            sections.append(StatusMenuSection(title: "Set Upstream", items: upstream))
        }
        sections.append(StatusMenuSection(items: [StatusMenuItem(title: "Copy Name") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(branch.name, forType: .string)
        }]))
        if !branch.isRemote {
            sections.append(StatusMenuSection(items: [
                StatusMenuItem(title: "Delete Branch…", isEnabled: !branch.isCurrent, isDestructive: true) {
                    Task { await git.confirmDelete(branch) }
                },
            ]))
        }
        return sections
    }
}
