import AppKit
import MeridianCore
import SwiftUI

/// The Settings window (Command-,): General, Editor, Terminal and Tools tabs
/// over `AppSettings`. Every control binds straight to the model, which
/// writes through to UserDefaults, so changes apply live with no Apply step
/// (vtx's `SettingsView` pattern).
struct SettingsView: View {
    let app: AppModel

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                GeneralSettings(settings: app.settings)
            }
            Tab("Editor", systemImage: "character.cursor.ibeam") {
                EditorSettings(settings: app.settings)
            }
            Tab("Terminal", systemImage: "apple.terminal") {
                TerminalSettings(settings: app.settings)
            }
            Tab("Tools", systemImage: "wrench.and.screwdriver") {
                ToolsSettings(app: app)
            }
        }
        .frame(width: 520)
        .scenePadding()
    }
}

// MARK: - General

/// App-wide behavior: the theme, background notifications, Git pulls and
/// OpenTofu's save actions.
private struct GeneralSettings: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Picker("Theme", selection: $settings.theme) {
                    ForEach(AppSettings.Theme.allCases) { theme in
                        Text(theme.title).tag(theme)
                    }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("Ayu Light or Ayu Dark, for every window, whatever the system’s appearance.")
                    .settingsFootnote()
            }
            Section {
                Toggle("Notify when long operations finish in the background", isOn: $settings.notifyInBackground)
            } footer: {
                Text("Plan, push, pull and fetch, when Meridian isn’t the active app.")
                    .settingsFootnote()
            }
            Section {
                Picker("Pull", selection: $settings.gitPullRebase) {
                    Text("Fast-forward only").tag(false)
                    Text("Rebase local commits").tag(true)
                }
            } header: {
                Text("Git")
            } footer: {
                Text("Fast-forward only refuses to pull when your branch and its upstream have both moved on; "
                     + "rebase replays your local commits on top of the upstream’s.")
                    .settingsFootnote()
            }
            Section {
                Toggle("Validate when saving a configuration file", isOn: $settings.tofuValidateOnSave)
                Toggle("Format .tf files when saving", isOn: $settings.tofuFormatOnSave)
            } header: {
                Text("OpenTofu")
            } footer: {
                Text("Validate runs tofu validate in the file’s root module and shows what it finds in the editor "
                     + "and the Problems popup. Format runs the file through tofu fmt before it is written.")
                    .settingsFootnote()
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Editor

/// Editor font and text layout. Shown live in the editor area until the
/// editor itself arrives in Phase 03.
private struct EditorSettings: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section {
                MonospacedFontPicker(title: "Font", selection: $settings.editorFontName)
                FontSizeStepper(size: $settings.editorFontSize)
            }
            Section {
                Stepper(value: $settings.tabWidth, in: AppSettings.Default.tabWidthRange) {
                    LabeledContent("Tab width", value: "\(settings.tabWidth) spaces")
                }
                Toggle("Insert spaces for tabs", isOn: $settings.insertSpaces)
                Toggle("Wrap lines", isOn: $settings.wrapLines)
                Toggle("Show line numbers", isOn: $settings.showLineNumbers)
            }
            RestoreDefaultsRow { settings.resetEditor() }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Terminal

/// The embedded terminal's shell and font.
private struct TerminalSettings: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section {
                TextField("Shell", text: $settings.terminalShell, prompt: Text(SearchPath.loginShell()))
            } footer: {
                Text("Leave empty to use your login shell. Applies to new terminal tabs.")
                    .settingsFootnote()
            }
            Section {
                MonospacedFontPicker(title: "Font", selection: $settings.terminalFontName)
                FontSizeStepper(size: $settings.terminalFontSize)
            }
            Section {
                Toggle("Minimal prompt", isOn: $settings.terminalMinimalPrompt)
            } footer: {
                Text("Shows a single ❯ in the accent colour in place of your shell's prompt (zsh and bash). Applies to new terminal tabs.")
                    .settingsFootnote()
            }
            RestoreDefaultsRow { settings.resetTerminal() }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Tools

/// Where git, tofu, aws and the linters are: an optional explicit path per
/// tool, what `Exec` actually resolved, a version check, and the search
/// path. Each linter also has its on/off switch here (ADR 0031).
private struct ToolsSettings: View {
    let app: AppModel

    var body: some View {
        Form {
            ForEach(Tool.all) { tool in
                ToolRow(tool: tool, app: app)
            }
            Section {
                DisclosureGroup("Search path") {
                    Text(app.tools.searchPath.joined(separator: "\n"))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack {
                    Text("From your login shell, the shell that ran mrd, and standard locations.")
                        .settingsFootnote()
                    Spacer()
                    Button("Reload") {
                        Task {
                            await Exec.shared.reloadSearchPath()
                            await app.tools.invalidate()
                            for tool in Tool.all { await app.tools.refresh(tool) }
                        }
                    }
                }
            }
            RestoreDefaultsRow { app.settings.resetTools() }
        }
        .formStyle(.grouped)
        .task {
            for tool in Tool.all { await app.tools.check(tool) }
        }
    }
}

/// One tool in Settings › Tools.
private struct ToolRow: View {
    let tool: Tool
    let app: AppModel

    var body: some View {
        Section(tool.displayName) {
            if Tool.linters.contains(tool) {
                Toggle("Lint open files", isOn: Binding(
                    get: { app.settings.lints(with: tool) },
                    set: { app.settings.setLints($0, with: tool) }
                ))
            }
            TextField("Path", text: Binding(
                get: { app.settings.toolPath(tool) },
                set: { app.settings.setToolPath($0, for: tool) }
            ), prompt: Text("Find \(tool.name) on the search path"))

            LabeledContent("Found") {
                switch app.tools.status(of: tool) {
                case .unknown:
                    ProgressView().controlSize(.small)
                case .found(let path):
                    Text(path).font(.callout.monospaced()).textSelection(.enabled)
                case .missing:
                    Text("Not found. \(tool.installHint)").foregroundStyle(.secondary)
                }
            }

            switch app.tools.versions[tool.name] {
            case .success(let version):
                LabeledContent("Version", value: version)
            case .failure(let error):
                CommandFailureView(error: error)
            case nil:
                EmptyView()
            }

            HStack {
                Spacer()
                if app.tools.checking.contains(tool.name) {
                    ProgressView().controlSize(.small)
                }
                Button("Check Version") {
                    Task { await app.tools.checkVersion(tool) }
                }
                .disabled(app.tools.checking.contains(tool.name))
            }
        }
    }
}

// MARK: - Shared controls

/// A picker of installed fixed-pitch fonts; "" is SF Mono (the system
/// monospaced font).
private struct MonospacedFontPicker: View {
    let title: String
    @Binding var selection: String

    private static let fonts: [String] = {
        let names = NSFontManager.shared.availableFontNames(with: .fixedPitchFontMask) ?? []
        return names.filter { !$0.hasPrefix(".") }.sorted()
    }()

    var body: some View {
        Picker(title, selection: $selection) {
            Text("SF Mono").tag("")
            Divider()
            ForEach(Self.fonts, id: \.self) { name in
                Text(NSFont(name: name, size: 12)?.displayName ?? name).tag(name)
            }
        }
    }
}

/// A point-size stepper within `AppSettings.Default.fontSizeRange`.
private struct FontSizeStepper: View {
    @Binding var size: Double

    var body: some View {
        Stepper(value: $size, in: AppSettings.Default.fontSizeRange, step: 1) {
            LabeledContent("Size", value: "\(Int(size)) pt")
        }
    }
}

/// A trailing Restore Defaults button for a tab.
private struct RestoreDefaultsRow: View {
    let action: () -> Void

    var body: some View {
        HStack {
            Spacer()
            Button("Restore Defaults", action: action)
        }
    }
}

private extension Text {
    /// The small secondary style for explanations under settings.
    func settingsFootnote() -> some View {
        font(.caption).foregroundStyle(.secondary)
    }
}

// MARK: - Fonts

extension AppSettings {
    /// The editor font; SF Mono when no name is set or the font is gone.
    var editorFont: NSFont {
        Self.font(named: editorFontName, size: editorFontSize)
    }

    /// The terminal font, with the same fallback.
    var terminalFont: NSFont {
        Self.font(named: terminalFontName, size: terminalFontSize)
    }

    /// The editor font's name for display ("SF Mono" for the system font,
    /// whose real name is an internal one like ".SF NS Mono").
    var editorFontDisplayName: String {
        editorFontName.isEmpty ? "SF Mono" : (editorFont.displayName ?? editorFontName)
    }

    private static func font(named name: String, size: Double) -> NSFont {
        if !name.isEmpty, let font = NSFont(name: name, size: size) { return font }
        return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }
}
