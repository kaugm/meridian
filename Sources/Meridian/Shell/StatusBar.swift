import MeridianCore
import MeridianEditor
import MeridianGit
import SwiftUI

/// The thin bar along the bottom of the window, and the one place for
/// controls that change what the window shows (ADR 0007). On the left the
/// Git branch, the AWS profile, the selected file's path and the caret; on
/// the right the selected file's language and
/// format menus, then the side pane's controls: the mode icons (Files,
/// Git, Tofu, AWS) and the terminal toggle, all drawn at `iconSize`. The
/// file filter's magnifying glass is in the Explorer's title row.
struct StatusBar: View {
    let project: ProjectModel
    let app: AppModel

    static let height: CGFloat = 24
    /// Every icon-only control here (and the Explorer's magnifying glass)
    /// fits this square, so SF Symbols and drawn glyphs match in size.
    static let iconSize: CGFloat = 13

    private var context: ActionContext { ActionContext(app: app, project: project) }
    private var textBuffer: Buffer? {
        project.editor.selected.flatMap { $0.content == .text ? $0 : nil }
    }

    var body: some View {
        HStack(spacing: 14) {
            branch
            awsProfile
            if let buffer = project.editor.selected {
                Text(buffer.path)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .layoutPriority(-1)
                    .help(buffer.path)
            }
            if let buffer = textBuffer {
                CaretStatus(buffer: buffer)
            }
            Spacer(minLength: 8)
            if let buffer = textBuffer {
                FormatMenus(buffer: buffer, settings: app.settings)
            }
            paneControls
        }
        .font(PaneStyle.chromeFont(size: 10))
        .foregroundStyle(.secondary)
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        // Menus ignore `.font`; the control size brings them down to caption size.
        .controlSize(.mini)
        .buttonStyle(.borderless)
        .padding(.horizontal, 10)
        .frame(height: Self.height)
        .background(PaneStyle.background)
    }

    /// The checked-out branch; clicking it opens the Git pane.
    @ViewBuilder private var branch: some View {
        if let head = project.git.head {
            Button {
                project.show(.git)
            } label: {
                HStack(spacing: 4) {
                    ModeGlyph.git.view.scaleEffect(0.8)
                    Text(head.displayName).lineLimit(1)
                }
            }
            .help(Self.branchHelp(head))
        }
    }

    /// The AWS profile this window's commands and new terminals use, or
    /// "default" when none is chosen (the AWS CLI then uses its default
    /// profile); clicking it opens the AWS pane.
    private var awsProfile: some View {
        let profile = project.executionContext.awsProfile
        return Button {
            project.show(.aws)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: ProjectState.SidebarMode.aws.systemImage)
                Text(profile ?? "default").lineLimit(1)
            }
        }
        .help(profile.map { "AWS profile \($0). Click to show the AWS pane." }
              ?? "No AWS profile chosen: the AWS CLI uses its default. Click to show the AWS pane.")
    }

    private static func branchHelp(_ head: GitHead) -> String {
        switch head {
        case .branch(let name): "On branch \(name). Click to show the Git pane."
        case .detached(let hash): "Detached at \(hash). Click to show the Git pane."
        }
    }

    /// Modes and terminal: icon-only buttons, the active one in the accent.
    private var paneControls: some View {
        HStack(spacing: 2) {
            ForEach(Array(ProjectState.SidebarMode.allCases.enumerated()), id: \.element) { index, mode in
                // `sidebarModes` is built from `allCases`, in order.
                control(MeridianCommands.sidebarModes[index],
                        active: project.state.sidebarVisible && project.state.sidebarMode == mode)
                    .overlay(alignment: .topTrailing) {
                        if mode == .aws && !app.environmentCredentialNames.isEmpty {
                            // ADR 0004: the warning stays in sight with the AWS pane closed.
                            Circle().fill(.orange).frame(width: 5, height: 5).offset(x: -4, y: 3)
                                .help(CredentialWarning.text(app))
                        }
                    }
            }
            control(MeridianCommands.toggleTerminalPane, active: project.state.terminalVisible)
        }
    }

    private func control(_ action: MeridianAction, active: Bool) -> some View {
        ActionButton(action, context, iconSize: Self.iconSize)
            .foregroundStyle(active ? AnyShapeStyle(PaneStyle.accent) : AnyShapeStyle(.tertiary))
            .frame(width: 24, height: Self.height)
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Caret position and selection length, and the large-file notice.
private struct CaretStatus: View {
    let buffer: Buffer

    var body: some View {
        HStack(spacing: 14) {
            Text("Ln \(buffer.cursor.line), Col \(buffer.cursor.column)")
                .monospacedDigit()
            if buffer.cursor.selectionLength > 0 {
                Text("\(buffer.cursor.selectionLength) selected").monospacedDigit()
            }
            if buffer.isLargeFile {
                Label("Large file", systemImage: "tortoise")
                    .help("Files over \(formatByteCount(TextFile.largeFileThreshold)) open as plain text: "
                          + "wrapping and highlighting are off.")
            }
        }
        .lineLimit(1)
    }
}

/// The selected file's language, indentation, encoding and line endings.
/// The last three are menus that change this file only.
private struct FormatMenus: View {
    let buffer: Buffer
    let settings: AppSettings

    var body: some View {
        HStack(spacing: 14) {
            Text(buffer.language.name)
            indentationMenu
            encodingMenu
            lineEndingMenu
        }
        .lineLimit(1)
    }

    private var tabWidth: Int { buffer.indentation?.width ?? settings.tabWidth }
    private var insertSpaces: Bool { buffer.indentation?.insertSpaces ?? settings.insertSpaces }

    private var indentationMenu: some View {
        Menu(insertSpaces ? "Spaces: \(tabWidth)" : "Tabs: \(tabWidth)") {
            Picker("Indent Using", selection: Binding(
                get: { insertSpaces },
                set: { buffer.indentation = .init(width: tabWidth, insertSpaces: $0) }
            )) {
                Text("Spaces").tag(true)
                Text("Tabs").tag(false)
            }
            .pickerStyle(.inline)
            Picker("Width", selection: Binding(
                get: { tabWidth },
                set: { buffer.indentation = .init(width: $0, insertSpaces: insertSpaces) }
            )) {
                ForEach([2, 4, 8], id: \.self) { Text("\($0)").tag($0) }
            }
            .pickerStyle(.inline)
            if buffer.indentation != nil {
                Divider()
                Button("Use Settings") { buffer.indentation = nil }
            }
        }
        .fixedSize()
        .help("Indentation for this file")
    }

    private var encodingMenu: some View {
        Menu(buffer.format.encoding.displayName + (buffer.format.hasBOM && buffer.format.encoding == .utf8 ? " BOM" : "")) {
            Text("Save With Encoding")
            ForEach(TextFormat.Encoding.allCases, id: \.self) { encoding in
                Button(encoding.displayName) {
                    var format = buffer.format
                    format.encoding = encoding
                    // UTF-16 needs a BOM to be recognized; UTF-8 does without.
                    format.hasBOM = encoding == .utf16LittleEndian || encoding == .utf16BigEndian
                    buffer.setFormat(format)
                }
                .disabled(encoding == buffer.format.encoding)
            }
        }
        .fixedSize()
        .help("Encoding, applied on the next save")
    }

    private var lineEndingMenu: some View {
        Menu(buffer.format.lineEnding.displayName + (buffer.hadMixedLineEndings ? " (mixed)" : "")) {
            ForEach(TextFormat.LineEnding.allCases, id: \.self) { ending in
                Button(ending.displayName) {
                    var format = buffer.format
                    format.lineEnding = ending
                    buffer.setFormat(format)
                }
                .disabled(ending == buffer.format.lineEnding)
            }
        }
        .fixedSize()
        .help(buffer.hadMixedLineEndings
              ? "The file mixes line endings; saving uses \(buffer.format.lineEnding.displayName) throughout."
              : "Line endings, applied on the next save")
    }
}
