import AppKit
import MeridianCore
import SwiftUI

/// The Power Menu (ADR 0041): a popup in the middle of the window with one
/// line to type on, what it found or can run under it, and a status line
/// at the foot, in the manner of Vim's command line.
///
/// The line's first character picks what it does (`PaletteMode`), and
/// `CommandPalette` builds the rows. Everything works from the keyboard:
/// the arrows (or Control-N and Control-P) choose, Return runs, Tab fills
/// in an example, Escape closes. With `/old => new` Return replaces the
/// chosen line, Shift-Return its file and Option-Return every match, after
/// a y/n question on the status line. It is a `StatusMenuPopup`, like
/// every other popup in the app (ADR 0022), so a click outside closes it.
@MainActor
enum PowerMenu {
    static let id = "power-menu"
    /// Fixed, so the menu stays centred and still while its rows change.
    static let size = NSSize(width: 680, height: 420)

    /// The mode a key opens the menu on in a pane that has the keyboard,
    /// as in Vim: `:` to go somewhere, `/` to search.
    static func mode(for event: NSEvent) -> PaletteMode? {
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return nil }
        return mode(for: event.characters ?? "")
    }

    static func mode(for characters: String) -> PaletteMode? {
        switch characters {
        case ":": .goTo
        case "/": .files
        default: nil
        }
    }

    /// Opens or closes the popup to match `FilesStore.isSearchOpen`.
    static func update(shown: Bool, project: ProjectModel, app: AppModel, openSettings: @escaping @MainActor () -> Void) {
        guard shown else {
            StatusMenuPopup.dismiss(id: id)
            return
        }
        guard let window = project.window else {
            project.files.closeSearch()
            return
        }
        let model = PowerMenuModel(project: project, app: app, openSettings: openSettings)
        StatusMenuPopup.present(id: id, in: window, size: size, placement: .center,
                                onKey: { model.handle($0) },
                                onClose: { model.closed() }) {
            PowerMenuView(model: model, files: project.files)
        }
    }
}

// MARK: - Model

/// The menu's rows, the chosen one and its keys. A class rather than view
/// state because the popup hands it keys before the text field sees them:
/// Option-Return and Escape mean something else to a text field.
@MainActor @Observable
final class PowerMenuModel {
    let project: ProjectModel
    private let app: AppModel
    private let openSettings: @MainActor () -> Void

    /// The chosen row, by id, so it stays chosen while results come in
    /// around it; nil for the first (or, in the empty menu, the prefix its
    /// shortcut stands for).
    private var selectedID: String?
    /// Where it was, for when it goes (a replaced line).
    private var lastIndex = 0
    /// A replace waiting for y or n.
    private(set) var confirming: ProjectModel.ReplaceTarget?
    /// Return was pressed before the results for the text were in: the
    /// first one runs when they are.
    private var submitsWhenReady = false
    /// The lines replaced since the text last changed. One that still
    /// matches (`vpc => my_vpc`) isn't replaced again by pressing Return
    /// once too often.
    private var replacedLines: Set<String> = []

    init(project: ProjectModel, app: AppModel, openSettings: @escaping @MainActor () -> Void) {
        self.project = project
        self.app = app
        self.openSettings = openSettings
    }

    private var files: FilesStore { project.files }

    var sections: [PaletteSection] {
        CommandPalette.sections(for: files.palette, project: project, app: app, openSettings: openSettings)
    }

    func selectedIndex(in items: [PaletteItem]) -> Int {
        guard let selectedID else {
            guard files.query.isEmpty, let mode = files.suggestedMode else { return 0 }
            return items.firstIndex { $0.id == CommandPalette.modeID(mode) } ?? 0
        }
        return items.firstIndex { $0.id == selectedID } ?? max(0, min(lastIndex, items.count - 1))
    }

    func isReplaced(_ item: PaletteItem) -> Bool { replacedLines.contains(item.id) }

    // MARK: Changes

    /// The text changed: the rows start over, and the searches that aren't
    /// `FilesStore`'s own follow it.
    func queryChanged() {
        selectedID = nil
        lastIndex = 0
        confirming = nil
        submitsWhenReady = false
        replacedLines = []
        let input = files.palette
        // Empty (any other mode) clears them.
        project.tofu.searchStates(CommandPalette.stateQuery(input) ?? "")
        project.git.searchCommits(CommandPalette.commitQuery(input) ?? "")
    }

    /// The results caught up with the text: a Return that came early runs.
    func resultsReady() {
        guard submitsWhenReady else { return }
        submitsWhenReady = false
        submit()
    }

    func closed() {
        files.closeSearch()
        project.tofu.searchStates("")
        project.git.searchCommits("")
    }

    // MARK: Keys

    /// Takes the keys that work the menu; the rest go to the text field.
    func handle(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if confirming != nil { return handleAnswer(event, modifiers) }
        switch (event.keyCode, modifiers) {
        case (125, []), (45, .control): move(1)                        // Down, Control-N
        case (126, []), (35, .control): move(-1)                       // Up, Control-P
        case (48, []): complete()                                      // Tab
        case (36, []), (76, []): submit()                              // Return, Enter
        case (36, .option), (76, .option): submitAlternate()
        case (36, .shift), (76, .shift): submitFile()
        case (_, [.command, .option]) where key == "c" && CommandPalette.hasTextOptions(files.palette):
            files.caseSensitive.toggle()
        case (_, [.command, .option]) where key == "r" && CommandPalette.hasTextOptions(files.palette):
            files.useRegex.toggle()
        default: return false
        }
        return true
    }

    /// While a replace waits for its answer: y or Return goes ahead, n or
    /// Escape doesn't, and nothing else is typed. Command shortcuts pass.
    private func handleAnswer(_ event: NSEvent, _ modifiers: NSEvent.ModifierFlags) -> Bool {
        if modifiers.contains(.command) { return false }
        switch (event.keyCode, event.charactersIgnoringModifiers?.lowercased()) {
        case (36, _), (76, _), (_, "y"): answer(true)
        case (53, _), (_, "n"): answer(false)
        default: NSSound.beep()
        }
        return true
    }

    private func move(_ step: Int) {
        let items = sections.flatMap(\.items)
        guard !items.isEmpty else { return }
        lastIndex = max(0, min(selectedIndex(in: items) + step, items.count - 1))
        selectedID = items[lastIndex].id
        submitsWhenReady = false
    }

    /// Tab fills in the chosen example or prefix.
    private func complete() {
        if let item = selected, case .complete(let text) = item.effect { files.query = text }
    }

    private var selected: PaletteItem? {
        let items = sections.flatMap(\.items)
        return items[safe: selectedIndex(in: items)]
    }

    // MARK: Running

    func submit() {
        let item = selected
        // A command can run at once; a search result only once the results
        // are the text's own.
        if item?.isResult ?? true, CommandPalette.isPending(files.palette, project: project) {
            submitsWhenReady = true
            return
        }
        guard let item else {
            NSSound.beep()
            return
        }
        activate(item)
    }

    /// Runs a row, closing the menu first so what it shows or focuses
    /// isn't under it; fills in its text; or replaces its line.
    func activate(_ item: PaletteItem) {
        switch item.effect {
        case .run(let perform):
            StatusMenuPopup.dismiss(id: PowerMenu.id)
            perform()
        case .complete(let text):
            files.query = text
        case .replace(let path, let line):
            guard project.canReplace, !replacedLines.contains(item.id) else {
                NSSound.beep()
                return
            }
            lastIndex = sections.flatMap(\.items).firstIndex { $0.id == item.id } ?? 0
            request(.line(path, line))
        case .note:
            NSSound.beep()
        }
    }

    /// Option-Return: replaces every match, or copies what the row stands
    /// for (a hash, an address, a value).
    func submitAlternate() {
        if files.replacement != nil {
            request(.all)
        } else if let copy = selected?.copy {
            StatusMenuPopup.dismiss(id: PowerMenu.id)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(copy, forType: .string)
        } else {
            NSSound.beep()
        }
    }

    /// Shift-Return: replaces the matches in the chosen line's file.
    private func submitFile() {
        guard case .replace(let path, _)? = selected?.effect else {
            NSSound.beep()
            return
        }
        request(.file(path))
    }

    /// Replaces `target`, asking first when that is more than one file's
    /// worth or deletes text (an arrow with nothing typed after it yet).
    private func request(_ target: ProjectModel.ReplaceTarget) {
        guard project.canReplace else {
            NSSound.beep()
            return
        }
        if target == .all || files.replacement?.isEmpty == true {
            confirming = target
        } else {
            perform(target)
        }
    }

    func answer(_ goesAhead: Bool) {
        guard let target = confirming else { return }
        confirming = nil
        if goesAhead { perform(target) }
    }

    private func perform(_ target: ProjectModel.ReplaceTarget) {
        if case .line(let path, let line) = target {
            // On to the next line, as Vim's `:s///c` goes.
            let items = sections.flatMap(\.items)
            let id = CommandPalette.matchID(path, line)
            replacedLines.insert(id)
            if let index = items.firstIndex(where: { $0.id == id }) {
                lastIndex = index
                selectedID = items[safe: index + 1]?.id ?? id
            }
        }
        project.replace(target)
    }
}

// MARK: - View

private struct PowerMenuView: View {
    let model: PowerMenuModel
    @Bindable var files: FilesStore
    @FocusState private var focused: Bool

    /// The side padding of every line, so text starts at one x.
    private static let inset: CGFloat = 14
    private static let fontSize: CGFloat = 12

    var body: some View {
        let sections = model.sections
        let items = sections.flatMap(\.items)
        let selected = model.selectedIndex(in: items)
        VStack(spacing: 0) {
            prompt
            Hairline(color: PaneStyle.divider)
            PaletteList(sections: sections, selectedID: items[safe: selected]?.id, model: model)
                .frame(maxHeight: .infinity)
            Hairline(color: PaneStyle.divider)
            PowerMenuStatusLine(model: model, item: items[safe: selected])
                .padding(.horizontal, Self.inset)
                .frame(height: 28)
        }
        .font(PaneStyle.chromeFont(size: Self.fontSize))
        .foregroundStyle(PaneStyle.text)
        .onAppear {
            model.queryChanged()
            placeCaret()
        }
        .onChange(of: files.searchFocusRequest) { placeCaret() }
        .onChange(of: files.query) { model.queryChanged() }
        .onChange(of: CommandPalette.isPending(files.palette, project: model.project)) { _, pending in
            if !pending { model.resultsReady() }
        }
    }

    /// The line to type on, with the text search's options at its end.
    private var prompt: some View {
        HStack(spacing: 10) {
            TextField(PaletteMode.text.placeholder, text: $files.query)
                .textFieldStyle(.plain)
                .font(PaneStyle.chromeFont(size: 14))
                .focused($focused)
                .accessibilityLabel("Power Menu")
            if CommandPalette.hasTextOptions(files.palette) {
                OptionToggle(text: "Aa", label: "Match Case (⌥⌘C)", isOn: $files.caseSensitive)
                OptionToggle(text: ".*", label: "Regular Expression (⌥⌘R)", isOn: $files.useRegex)
            }
        }
        .padding(.horizontal, Self.inset)
        .frame(height: 44)
    }

    /// Focuses the line with the caret at its end. Focusing a field
    /// selects all of it, so the first key would wipe out the prefix.
    private func placeCaret() {
        DispatchQueue.main.async {
            focused = true
            DispatchQueue.main.async {
                guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView else { return }
                let length = (editor.string as NSString).length
                editor.setSelectedRange(NSRange(location: length, length: 0))
            }
        }
    }
}

/// The foot of the menu: the mode's name as Vim shows its own, what was
/// found, and what the keys do to the chosen row. A replace's question
/// takes its place until it is answered.
private struct PowerMenuStatusLine: View {
    let model: PowerMenuModel
    let item: PaletteItem?

    var body: some View {
        let project = model.project
        HStack(spacing: 12) {
            if let target = model.confirming {
                let question = project.replaceQuestion(for: target)
                Text(question.title).foregroundStyle(PaneStyle.orange).fixedSize()
                Text(question.detail).foregroundStyle(.secondary).truncationMode(.tail).help(question.detail)
                Spacer(minLength: 0)
                Button("y replace") { model.answer(true) }
                Button("n cancel") { model.answer(false) }
            } else {
                Text(CommandPalette.modeName(project.files).uppercased())
                    .foregroundStyle(PaneStyle.orange)
                    .fixedSize()
                Text(CommandPalette.status(project.files.palette, project: project) ?? "")
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(hints).foregroundStyle(.tertiary).fixedSize()
            }
        }
        .lineLimit(1)
        .font(PaneStyle.chromeFont(size: StatusBar.fontSize))
        .buttonStyle(PopupButtonStyle())
    }

    private var hints: String {
        var hints: [String] = []
        switch item?.effect {
        case .run: hints.append("↩ \(item?.verb ?? "run")")
        case .complete: hints.append("↩ fill in")
        case .replace: hints += ["↩ line", "⇧↩ file", "⌥↩ all"]
        case .note, nil: break
        }
        if item?.copy != nil { hints.append("⌥↩ copy") }
        return (hints + ["⎋ close"]).joined(separator: "  ")
    }
}

/// The rows, under headings where a search finds two kinds of thing. At
/// most some 1,500 (500 names and `TextSearch.matchLimit` lines), drawn as
/// they scroll into view, so a lazy stack is enough (ADR 0005).
private struct PaletteList: View {
    let sections: [PaletteSection]
    let selectedID: String?
    let model: PowerMenuModel

    /// A heading or an item. One flat list, with the ids `ForEach` gives
    /// them: with a list per section and an `id` on each row, the lazy
    /// stack kept drawing a row's old text when only its text changed.
    private struct Row: Identifiable {
        enum Content {
            case heading(String)
            case item(PaletteItem)
        }

        let id: String
        let content: Content
    }

    private var rows: [Row] {
        sections.flatMap { section in
            (section.title.map { [Row(id: "heading.\($0)", content: .heading($0))] } ?? [])
                + section.items.map { Row(id: $0.id, content: .item($0)) }
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        switch row.content {
                        case .heading(let title):
                            Text(title)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .frame(height: PaletteRow.height)
                        case .item(let item):
                            PaletteRow(item: item, isSelected: item.id == selectedID,
                                       isDone: model.isReplaced(item))
                                .onTapGesture { model.activate(item) }
                        }
                    }
                }
                .padding(4)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: selectedID) { if let selectedID { proxy.scrollTo(selectedID) } }
        }
    }
}

/// One row, all text: a lead column (a prefix, a hash, `path:line`), the
/// title with what matched highlighted, a muted detail, and a shortcut.
private struct PaletteRow: View {
    static let height: CGFloat = 24

    let item: PaletteItem
    let isSelected: Bool
    /// A line already replaced.
    let isDone: Bool

    var body: some View {
        HStack(spacing: 10) {
            if let lead = item.lead {
                Text(lead.text)
                    .foregroundStyle(lead.isAccented ? AnyShapeStyle(PaneStyle.accent) : AnyShapeStyle(.secondary))
                    .truncationMode(.head)
                    .frame(width: lead.width, alignment: .leading)
                    .help(lead.text)
            }
            Text(item.styledTitle)
                .foregroundStyle(item.isActionable ? AnyShapeStyle(PaneStyle.text) : AnyShapeStyle(.secondary))
                .truncationMode(item.truncatesMiddle ? .middle : .tail)
                .layoutPriority(1)
            if item.isChecked || isDone {
                Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            if let detail = item.detail {
                Text(detail).foregroundStyle(.tertiary).truncationMode(.tail)
            }
            Spacer(minLength: 0)
            if let trailing = item.trailing {
                Text(trailing).foregroundStyle(.secondary).fixedSize()
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(height: Self.height)
        .background {
            if isSelected { RoundedRectangle(cornerRadius: 3).fill(PaneStyle.selectedTab) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}

/// A text search option, in the accent while on.
private struct OptionToggle: View {
    let text: String
    let label: String
    @Binding var isOn: Bool

    var body: some View {
        Button(text) { isOn.toggle() }
            .buttonStyle(.plain)
            .foregroundStyle(isOn ? AnyShapeStyle(PaneStyle.accent) : AnyShapeStyle(.tertiary))
            .help(label)
            .accessibilityLabel(label)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

extension Array {
    /// The element at `index`, or nil when it is out of range.
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
