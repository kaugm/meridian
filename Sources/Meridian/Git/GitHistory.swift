import AppKit
import MeridianCore
import MeridianGit
import SwiftUI

// MARK: History view

/// The Git pane's History view (Phase 07): a filter field, then the
/// commits to pull and to push (as of the last fetch) and the branch's
/// history, newest first. History loads 200 commits at a time as the list
/// scrolls, so a repository with 100k commits opens at once; the rows are
/// an AppKit table (ADR 0005). Choosing a commit shows its detail in the
/// editor area.
struct HistoryView: View {
    let git: GitStore

    var body: some View {
        VStack(spacing: 0) {
            HistoryFilterField(git: git)
            Hairline(color: PaneStyle.divider)
            content
        }
        .task(id: git.historyKey) { await git.reloadHistory() }
    }

    @ViewBuilder private var content: some View {
        if let error = git.historyError {
            CommandFailureView(error: error) { Task { await git.reloadHistory() } }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if git.status?.branch.isUnborn == true {
            message("No commits yet.")
        } else if git.history.isEmpty {
            if git.isLoadingHistory {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                message(git.historyFilter.isEmpty ? "No commits." : "No commits match.")
            }
        } else {
            HistoryTable(rows: rows, selectedHash: git.commitDetail?.commit.hash, actions: actions)
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(PaneStyle.chromeFont(size: 12))
            .foregroundStyle(.secondary)
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Incoming and outgoing first (unfiltered only), then the history.
    private var rows: [HistoryRow] {
        var rows: [HistoryRow] = []
        if git.historyFilter.isEmpty, !git.incoming.isEmpty || !git.outgoing.isEmpty {
            if !git.incoming.isEmpty {
                rows.append(.header("Incoming", count: git.incoming.count, detail: "to pull"))
                rows += git.incoming.map { .commit($0, .incoming) }
            }
            if !git.outgoing.isEmpty {
                rows.append(.header("Outgoing", count: git.outgoing.count, detail: "to push"))
                rows += git.outgoing.map { .commit($0, .outgoing) }
            }
            rows.append(.header("History", count: nil, detail: git.head?.displayName ?? ""))
        }
        rows += git.history.map { .commit($0, .history) }
        if git.isLoadingHistory && !git.historyComplete { rows.append(.loading) }
        return rows
    }

    private var actions: HistoryTable.Actions {
        HistoryTable.Actions(
            open: { git.openCommit($0) },
            loadMore: { Task { await git.loadMoreHistory() } },
            copyHash: { git.copyHash($0) },
            newBranch: { git.newBranch(from: $0.hash, label: $0.shortHash) },
            filterByAuthor: { git.historyFilter = GitLog.Filter(.author, $0.authorEmail) })
    }
}

/// The filter: a menu for what it matches (message, author or path) and
/// the text. Show File History fills in a path.
private struct HistoryFilterField: View {
    @Bindable var git: GitStore

    var body: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(GitLog.Filter.Kind.allCases, id: \.self) { kind in
                    Toggle(kind.title, isOn: Binding(get: { git.historyFilter.kind == kind },
                                                     set: { _ in git.historyFilter.kind = kind }))
                }
            } label: {
                Text(git.historyFilter.kind.title)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("What the filter matches")
            TextField(placeholder, text: $git.historyFilter.text)
                .textFieldStyle(.plain)
            if !git.historyFilter.isEmpty {
                Button { git.historyFilter.text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.tertiary)
                    .help("Clear Filter")
            }
        }
        .font(PaneStyle.chromeFont(size: 11.5))
        .padding(.horizontal, 12)
        .frame(height: 26)
    }

    private var placeholder: String {
        switch git.historyFilter.kind {
        case .message: "Filter by message"
        case .author: "Filter by author name or email"
        case .path: "Filter by file or folder"
        }
    }
}

// MARK: - Rows

/// One row of the History table.
enum HistoryRow: Equatable {
    enum Group { case incoming, outgoing, history }

    case header(String, count: Int?, detail: String)
    case commit(GitCommit, Group)
    /// The next page is on its way.
    case loading

    var id: String {
        switch self {
        case .header(let title, _, _): "header:" + title
        case .commit(let commit, let group): "\(group):" + commit.hash
        case .loading: "loading"
        }
    }

    var commit: GitCommit? {
        if case .commit(let commit, _) = self { return commit }
        return nil
    }
}

// MARK: - Table

/// The history rows in an `NSTableView`: two-line commit rows (subject;
/// hash, author, age and refs), group headers, and a row for the page
/// being loaded. When a row near the end is drawn, the next page loads.
struct HistoryTable: NSViewRepresentable {
    struct Actions {
        let open: (GitCommit) -> Void
        let loadMore: () -> Void
        let copyHash: (GitCommit) -> Void
        let newBranch: (GitCommit) -> Void
        let filterByAuthor: (GitCommit) -> Void
    }

    let rows: [HistoryRow]
    let selectedHash: String?
    let actions: Actions

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = HoverTableView()
        table.style = .plain
        table.headerView = nil
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = true
        table.focusRingType = .none
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("commit"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        let menu = NSMenu()
        menu.delegate = context.coordinator
        table.menu = menu
        table.onReturn = { [weak coordinator = context.coordinator] in coordinator?.openSelected() }

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        context.coordinator.table = table
        context.coordinator.update(self)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.update(self)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        weak var table: HoverTableView?
        private var rows: [HistoryRow] = []
        private var actions: Actions?
        /// Set while the table's selection is changed from the model, so it
        /// isn't taken for a click.
        private var syncing = false
        private var menuTargets: [MenuTarget] = []

        static let commitHeight: CGFloat = 38
        static let headerHeight: CGFloat = 24

        func update(_ view: HistoryTable) {
            actions = view.actions
            guard let table else { return }
            let old = rows
            rows = view.rows
            if old.map(\.id) != rows.map(\.id) {
                // A next page only appends: insert it, so the scroll position
                // and the row under the pointer stay put.
                let oldIDs = old.filter { $0 != .loading }.map(\.id)
                if !oldIDs.isEmpty, rows.count >= oldIDs.count, Array(rows.prefix(oldIDs.count).map(\.id)) == oldIDs {
                    let keep = oldIDs.count
                    if old.count > keep { table.removeRows(at: IndexSet(keep..<old.count)) }
                    table.insertRows(at: IndexSet(keep..<rows.count))
                } else {
                    table.reloadData()
                }
            } else if old != rows {
                table.reloadData(forRowIndexes: IndexSet(rows.indices.filter { old[$0] != rows[$0] }),
                                 columnIndexes: [0])
            }
            syncSelection(view.selectedHash)
            table.updateHover()
        }

        private func syncSelection(_ hash: String?) {
            guard let table else { return }
            let index = hash.flatMap { hash in rows.firstIndex { $0.commit?.hash == hash } }
            let current = table.selectedRow
            if let index, index != current {
                syncing = true
                table.selectRowIndexes([index], byExtendingSelection: false)
                syncing = false
            } else if index == nil, current >= 0, hash == nil {
                syncing = true
                table.deselectAll(nil)
                syncing = false
            }
        }

        func openSelected() {
            guard let table, table.selectedRow >= 0, let commit = rows[table.selectedRow].commit else { return }
            actions?.open(commit)
        }

        // MARK: Data source and delegate

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            if row >= rows.count - 40 { actions?.loadMore() }
            switch rows[row] {
            case .header(let title, let count, let detail):
                let cell = tableView.makeView(withIdentifier: HistoryHeaderCell.identifier, owner: nil)
                    as? HistoryHeaderCell ?? HistoryHeaderCell()
                cell.configure(title: title, count: count, detail: detail)
                return cell
            case .commit(let commit, let group):
                let cell = tableView.makeView(withIdentifier: CommitCell.identifier, owner: nil)
                    as? CommitCell ?? CommitCell()
                cell.configure(commit, group: group)
                return cell
            case .loading:
                let cell = tableView.makeView(withIdentifier: HistoryHeaderCell.identifier, owner: nil)
                    as? HistoryHeaderCell ?? HistoryHeaderCell()
                cell.configure(title: "Loading…", count: nil, detail: "")
                return cell
            }
        }

        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            rows[row].commit == nil ? Self.headerHeight : Self.commitHeight
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            rows[row].commit != nil
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            FileRowView()
        }

        func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
            (rowView as? FileRowView)?.isHovered = row == (tableView as? HoverTableView)?.hoveredRow
                && rows[row].commit != nil
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !syncing else { return }
            openSelected()
        }

        // MARK: Context menu

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            menuTargets.removeAll()
            guard let table, table.clickedRow >= 0, let commit = rows[table.clickedRow].commit,
                  let actions else { return }
            add("Show Commit", to: menu) { actions.open(commit) }
            add("Copy Hash", to: menu) { actions.copyHash(commit) }
            menu.addItem(.separator())
            add("New Branch from Here…", to: menu) { actions.newBranch(commit) }
            add("Show Commits by \(commit.authorName)", to: menu) { actions.filterByAuthor(commit) }
        }

        private func add(_ title: String, to menu: NSMenu, _ perform: @escaping @MainActor () -> Void) {
            let target = MenuTarget(perform)
            menuTargets.append(target)
            let item = NSMenuItem(title: title, action: #selector(MenuTarget.invoke), keyEquivalent: "")
            item.target = target
            menu.addItem(item)
        }
    }
}

/// A table that tracks the row under the pointer, for the hover wash
/// (`FileRowView`), the way the Files tree does, and opens the selected
/// row on Return. The OpenTofu pane's `StateTree` uses it too.
final class HoverTableView: NSTableView {
    private(set) var hoveredRow = -1
    private var hoverArea: NSTrackingArea?
    var onReturn: (() -> Void)?
    /// Takes a key before the table does; answers whether it was used.
    var onKey: ((NSEvent) -> Bool)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited,
                                                          .activeInActiveApp, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateHover()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        setHoveredRow(-1)
    }

    override func scrollWheel(with event: NSEvent) {
        super.scrollWheel(with: event)
        updateHover()
    }

    func updateHover() {
        guard let window else { return setHoveredRow(-1) }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let row = visibleRect.contains(point) ? row(at: point) : -1
        setHoveredRow(row >= 0 && delegate?.tableView?(self, shouldSelectRow: row) != false ? row : -1)
    }

    private func setHoveredRow(_ row: Int) {
        guard row != hoveredRow else { return }
        if hoveredRow >= 0, hoveredRow < numberOfRows {
            (rowView(atRow: hoveredRow, makeIfNecessary: false) as? FileRowView)?.isHovered = false
        }
        hoveredRow = row
        if row >= 0, row < numberOfRows {
            (rowView(atRow: row, makeIfNecessary: false) as? FileRowView)?.isHovered = true
        }
    }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) == true { return }
        if event.keyCode == 36 || event.keyCode == 76 {
            onReturn?()
            return
        }
        super.keyDown(with: event)
    }
}

/// A commit row: the subject (with ↓ or ↑ for incoming and outgoing
/// commits), then the short hash, author, age and any branches or tags
/// pointing at it in the accent colour.
final class CommitCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("CommitCell")

    private let subject = NSTextField(labelWithString: "")
    private let meta = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        for label in [subject, meta] {
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            addSubview(label)
        }
        subject.font = PaneStyle.chromeNSFont(size: 12)
        subject.textColor = PaneStyle.textColor
        meta.font = PaneStyle.chromeNSFont(size: 10.5)
        meta.textColor = .secondaryLabelColor
        NSLayoutConstraint.activate([
            subject.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            subject.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            subject.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            meta.leadingAnchor.constraint(equalTo: subject.leadingAnchor),
            meta.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            meta.topAnchor.constraint(equalTo: subject.bottomAnchor, constant: 1),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(_ commit: GitCommit, group: HistoryRow.Group) {
        let mark = switch group {
        case .incoming: "↓ "
        case .outgoing: "↑ "
        case .history: ""
        }
        subject.stringValue = mark + (commit.subject.isEmpty ? "(no message)" : commit.subject)
        subject.toolTip = commit.subject
        let text = NSMutableAttributedString(
            string: "\(commit.shortHash) · \(commit.authorName) · \(GitPopups.relative(commit.date))",
            attributes: [.foregroundColor: NSColor.secondaryLabelColor])
        let refs = commit.refs.map { $0.replacingOccurrences(of: "HEAD -> ", with: "") }.filter { $0 != "HEAD" }
        if !refs.isEmpty {
            text.append(NSAttributedString(string: "  " + refs.joined(separator: " "),
                                           attributes: [.foregroundColor: PaneStyle.accentColor]))
        }
        text.addAttribute(.font, value: PaneStyle.chromeNSFont(size: 10.5), range: NSRange(location: 0, length: text.length))
        meta.attributedStringValue = text
        setAccessibilityLabel("\(commit.subject), \(commit.authorName), \(GitPopups.relative(commit.date))")
    }
}

/// A group's title in the History table ("INCOMING 3 to pull"), or the
/// row shown while the next page loads.
final class HistoryHeaderCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("HistoryHeaderCell")
    private let label = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(title: String, count: Int?, detail: String) {
        let text = NSMutableAttributedString(string: title.uppercased(), attributes: [
            .font: PaneStyle.chromeNSFont(size: 10.5, weight: .semibold),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        let tail = [count.map(String.init), detail.isEmpty ? nil : detail].compactMap { $0 }.joined(separator: " ")
        if !tail.isEmpty {
            text.append(NSAttributedString(string: "  " + tail, attributes: [
                .font: PaneStyle.chromeNSFont(size: 10.5),
                .foregroundColor: NSColor.tertiaryLabelColor,
            ]))
        }
        label.attributedStringValue = text
    }
}

// MARK: - Commit detail

/// A commit in the editor area (Phase 07): a header bar like the diff's,
/// then the message, who and when, the parents (each opens that commit),
/// and the files it changed. Choosing a file shows its diff against the
/// first parent; closing the diff comes back here. Esc or choosing a tab
/// closes it.
struct CommitDetailArea: View {
    let model: CommitDetailModel
    let git: GitStore

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline(color: PaneStyle.divider).editorInset()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    message
                    facts
                    files
                }
                .padding(.vertical, 16)
                .editorInset()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(PaneStyle.background)
    }

    private var commit: GitCommit { model.commit }

    private var header: some View {
        HStack(spacing: 10) {
            ModeGlyph.git.icon(size: 12).foregroundStyle(.secondary)
            Text(commit.shortHash)
                .font(PaneStyle.chromeFont(size: 12))
            Text(commit.subject)
                .font(PaneStyle.chromeFont(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button { git.copyHash(commit) } label: { Image(systemName: "doc.on.doc") }
                .help("Copy Hash")
            Button { git.newBranch(from: commit.hash, label: commit.shortHash) } label: {
                Image(systemName: "arrow.triangle.branch")
            }
            .help("New Branch from Here…")
            Button { git.closeDetail() } label: { Image(systemName: "xmark") }
                .help("Close Commit")
                .keyboardShortcut(.cancelAction)
        }
        .buttonStyle(.borderless)
        .editorInset()
        .frame(height: 30)
    }

    @ViewBuilder private var message: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(commit.subject.isEmpty ? "(no message)" : commit.subject)
                .font(.system(size: 15, weight: .semibold))
                .textSelection(.enabled)
            if let body = model.detail?.body, !body.isEmpty {
                Text(body)
                    .font(PaneStyle.chromeFont(size: 12))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var facts: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 5) {
            GridRow {
                label("Commit")
                HStack(spacing: 6) {
                    Text(commit.hash).textSelection(.enabled)
                    Button { git.copyHash(commit) } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.borderless)
                        .help("Copy Hash")
                }
            }
            GridRow {
                label("Author")
                Text("\(commit.authorName) <\(commit.authorEmail)>  \(Self.format(commit.date))")
                    .textSelection(.enabled)
            }
            if let detail = model.detail,
               detail.committerName != commit.authorName || detail.committerDate != commit.date {
                GridRow {
                    label("Committer")
                    Text("\(detail.committerName) <\(detail.committerEmail)>  \(Self.format(detail.committerDate))")
                        .textSelection(.enabled)
                }
            }
            GridRow {
                label(commit.parents.count == 1 ? "Parent" : "Parents")
                if commit.parents.isEmpty {
                    Text("None (the first commit)").foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 8) {
                        ForEach(commit.parents, id: \.self) { parent in
                            Button(String(parent.prefix(7))) { git.openCommit(hash: parent) }
                                .buttonStyle(.link)
                                .help("Show \(parent)")
                        }
                    }
                }
            }
            if !commit.refs.isEmpty {
                GridRow {
                    label("Refs")
                    Text(commit.refs.joined(separator: ", ")).foregroundStyle(PaneStyle.accent)
                }
            }
        }
        .font(PaneStyle.chromeFont(size: 11.5))
    }

    @ViewBuilder private var files: some View {
        if let error = model.error {
            CommandFailureView(error: error) { Task { await model.load() } }
        } else if let detail = model.detail {
            VStack(alignment: .leading, spacing: 0) {
                Text("\(detail.files.count) CHANGED \(detail.files.count == 1 ? "FILE" : "FILES")"
                     + (commit.isMerge ? " · AGAINST THE FIRST PARENT" : ""))
                    .font(PaneStyle.chromeFont(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 4)
                ForEach(detail.files) { file in
                    ChangedFileRow(file: file) { git.openDiff(file, in: commit) }
                        // The hover wash reaches out; the letters line up with the text.
                        .padding(.horizontal, -ChangedFileRow.washOutset)
                }
            }
        } else if model.isLoading {
            ProgressView().controlSize(.small)
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
    }

    private static func format(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened) + " (" + GitPopups.relative(date) + ")"
    }
}

/// A file in the commit detail: its status letter in its colour, its name,
/// where it moved from, and its folder. A click shows its diff.
private struct ChangedFileRow: View {
    let file: GitCommitDetail.ChangedFile
    let open: () -> Void
    @State private var hovering = false

    /// Space between the row's content and the ends of its hover wash.
    static let washOutset: CGFloat = 6

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Text(file.status.letter)
                    .font(PaneStyle.chromeFont(size: 11, weight: .semibold))
                    .foregroundStyle(GitStyle.swiftUIColor(for: file.status))
                    .frame(width: 12)
                    .help(file.status.label)
                Text((file.path as NSString).lastPathComponent)
                    .strikethrough(file.status == .deleted)
                if let old = file.oldPath {
                    Text("← \(old)").foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head)
                }
                let folder = (file.path as NSString).deletingLastPathComponent
                if !folder.isEmpty, file.oldPath == nil {
                    Text(folder).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head)
                }
                Spacer(minLength: 0)
            }
            .font(PaneStyle.chromeFont(size: 12))
            .padding(.horizontal, Self.washOutset)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 4).fill(hovering ? PaneStyle.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Show the diff of \(file.path)")
        .accessibilityLabel("\(file.path), \(file.status.label)")
    }
}
