import Foundation
import MeridianGit

/// The rows of the status bar's two Git popups (ADR 0024), built from
/// `GitStore` when a popup opens. They use `StatusMenuPopup`'s look (ADR
/// 0022): info rows report what the branch is and how it stands, then the
/// choices act on it.
@MainActor enum GitPopups {
    /// How many local branches the branch popup lists; the newest first.
    static let localBranchLimit = 12
    static let remoteBranchLimit = 6

    // MARK: Branch

    /// The branch item's popup: where the branch is, its last commit and
    /// local changes; then Source Control, New Branch and Commit; then the
    /// branches to switch to, newest first, and remote branches with no
    /// local branch yet.
    static func branchSections(_ git: GitStore) -> [StatusMenuSection] {
        var sections: [StatusMenuSection] = []
        var about: [StatusMenuItem] = []
        if let status = git.status {
            switch (status.branch.head, status.branch.upstream) {
            case (let head?, let upstream?):
                about.append(.info("On \(head)", detail: "tracks \(upstream)"))
            case (let head?, nil):
                about.append(.info("On \(head)", detail: "no upstream"))
            case (nil, _):
                about.append(.info("Detached HEAD", detail: git.head?.displayName))
            }
            if let commit = git.lastCommit {
                about.append(.info("\(commit.hash) \(truncate(commit.subject, 40))", detail: relative(commit.date)))
            } else if status.branch.isUnborn {
                about.append(.info("No commits yet"))
            }
            about.append(.info(changeSummary(git)))
        } else {
            about.append(.info(git.head.map { "On \($0.displayName)" } ?? "Reading status…"))
        }
        sections.append(StatusMenuSection(items: about))

        let hasCommits = !(git.status?.branch.isUnborn ?? true)
        sections.append(StatusMenuSection(items: [
            StatusMenuItem(title: "Show Source Control") {
                git.paneView = .changes
                git.showPane()
            },
            StatusMenuItem(title: "Show History", isEnabled: hasCommits) { git.showHistory() },
            StatusMenuItem(title: "Commit…", isEnabled: git.stagedCount > 0) { git.promptCommit() },
        ]))
        sections.append(StatusMenuSection(items: [
            StatusMenuItem(title: "Switch Branch…", detail: "all branches") { git.showBranches() },
            StatusMenuItem(title: "New Branch…", isEnabled: hasCommits) { git.isCreatingBranch = true },
        ]))

        return sections + choiceSections(git)
    }

    /// The pane's branch menu (ADR 0040): the branches to switch to, then
    /// the full list and New Branch.
    static func switchSections(_ git: GitStore) -> [StatusMenuSection] {
        let hasCommits = !(git.status?.branch.isUnborn ?? true)
        return choiceSections(git) + [StatusMenuSection(items: [
            StatusMenuItem(title: "All Branches…") { git.showBranches() },
            StatusMenuItem(title: "New Branch…", isEnabled: hasCommits) { git.isCreatingBranch = true },
        ])]
    }

    /// The branches to switch to, newest first, and the remote branches
    /// with no local branch yet.
    private static func choiceSections(_ git: GitStore) -> [StatusMenuSection] {
        var sections: [StatusMenuSection] = []
        let local = git.branches.filter { !$0.isRemote }
        if !local.isEmpty {
            // The current branch always shows, even if older than the rest.
            var shown = Array(local.prefix(localBranchLimit))
            if let current = local.first(where: \.isCurrent), !shown.contains(current) { shown[shown.count - 1] = current }
            sections.append(StatusMenuSection(title: "Recent Branches", items: shown.map { branch in
                StatusMenuItem(title: branch.name, detail: branchDetail(branch), isChecked: branch.isCurrent,
                               key: branch.id) {
                    Task { await git.switchTo(branch) }
                }
            }))
        }
        let localNames = Set(local.map(\.name))
        let remote = git.branches.filter { $0.isRemote && !localNames.contains($0.localName) }
        if !remote.isEmpty {
            sections.append(StatusMenuSection(title: "Check Out Remote Branch",
                                              items: remote.prefix(remoteBranchLimit).map { branch in
                StatusMenuItem(title: branch.name, detail: relative(branch.date), key: branch.id) {
                    Task { await git.switchTo(branch) }
                }
            }))
        }
        return sections
    }

    /// "2 staged · 3 changed · 1 untracked", or that there is nothing.
    static func changeSummary(_ git: GitStore) -> String {
        var parts: [String] = []
        if git.conflictCount > 0 { parts.append("\(git.conflictCount) conflicted") }
        if git.stagedCount > 0 { parts.append("\(git.stagedCount) staged") }
        let changed = git.changes[.unstaged]?.count ?? 0
        if changed > 0 { parts.append("\(changed) changed") }
        let untracked = git.changes[.untracked]?.count ?? 0
        if untracked > 0 { parts.append("\(untracked) untracked") }
        return parts.isEmpty ? "No local changes" : parts.joined(separator: " · ")
    }

    private static func branchDetail(_ branch: GitBranch) -> String {
        if branch.isGone { return "upstream gone" }
        if branch.ahead > 0 || branch.behind > 0 { return "↑\(branch.ahead) ↓\(branch.behind)" }
        return relative(branch.date)
    }

    // MARK: Sync

    /// The sync item's popup: the upstream and the counts (as of the last
    /// fetch), then Sync, Pull, Push and Fetch, which run in the background
    /// with their progress in the Git pane (ADR 0025). Choosing one is the
    /// go-ahead, so nothing asks again.
    static func syncSections(_ git: GitStore) -> [StatusMenuSection] {
        guard let sync = git.sync else { return [] }
        let branch = git.head?.displayName ?? "this branch"
        let remote = git.publishRemote ?? "origin"
        switch sync {
        case .tracking(let upstream, let ahead, let behind):
            return [
                StatusMenuSection(items: [
                    .info("\(branch) → \(upstream)"),
                    .info("\(ahead) to push · \(behind) to pull"),
                    .info("As of the last fetch"),
                ]),
                StatusMenuSection(items: [
                    StatusMenuItem(title: ahead > 0 ? "Sync (Pull, then Push)" : "Sync (Pull)",
                                   detail: git.pullRebases() ? "rebase" : "fast-forward") {
                        git.syncWithRemote()
                    },
                    StatusMenuItem(title: "Pull", detail: behind > 0 ? "↓\(behind)" : nil) { git.pull() },
                    StatusMenuItem(title: "Push", detail: ahead > 0 ? "↑\(ahead)" : nil, isEnabled: ahead > 0) {
                        git.push()
                    },
                    StatusMenuItem(title: "Fetch") { git.fetch() },
                ]),
            ]
        case .unpublished, .gone:
            var about: [StatusMenuItem] = []
            if case .gone(let upstream) = sync {
                about = [.info("\(upstream) is gone from the remote")]
            } else {
                about = [.info("\(branch) has no upstream")]
            }
            return [
                StatusMenuSection(items: about),
                StatusMenuSection(items: [
                    StatusMenuItem(title: "Publish Branch to \(remote)") { git.syncWithRemote() },
                    StatusMenuItem(title: "Fetch") { git.fetch() },
                ]),
            ]
        }
    }

    // MARK: Formatting

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()

    /// "2 hr. ago", "3 days ago".
    static func relative(_ date: Date) -> String {
        guard date.timeIntervalSince1970 > 0 else { return "" }
        return relativeFormatter.localizedString(for: date, relativeTo: Date())
    }

    static func truncate(_ text: String, _ limit: Int) -> String {
        text.count > limit ? String(text.prefix(limit - 1)) + "…" : text
    }
}
