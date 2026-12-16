import Foundation
import Observation

/// App-wide preferences, edited in the Settings window and stored in
/// UserDefaults (`dev.meridian.app`).
///
/// The pattern is vtx's `Config`, moved to Observation: every property writes
/// through to UserDefaults as it changes, and views that read a property
/// re-render when it does, so edits apply live with no Save or Apply step.
/// It is called `AppSettings`, not `Settings`, so it does not clash with
/// SwiftUI's `Settings` scene in the app target.
///
/// Per-project choices (AWS profile, layout) are not here; they are in
/// `ProjectState`.
@MainActor
@Observable
public final class AppSettings {
    /// UserDefaults keys. Existing keys must never be renamed, or users lose
    /// their settings.
    public enum Key {
        public static let notifyInBackground = "NotifyInBackground"
        public static let theme = "Appearance.Theme"
        public static let editorFontName = "Editor.FontName"
        public static let editorFontSize = "Editor.FontSize"
        public static let tabWidth = "Editor.TabWidth"
        public static let insertSpaces = "Editor.InsertSpaces"
        public static let wrapLines = "Editor.WrapLines"
        public static let showLineNumbers = "Editor.ShowLineNumbers"
        public static let terminalShell = "Terminal.Shell"
        public static let terminalFontName = "Terminal.FontName"
        public static let terminalFontSize = "Terminal.FontSize"
        public static let terminalMinimalPrompt = "Terminal.MinimalPrompt"
        public static let gitPullRebase = "Git.PullRebase"
        public static let tofuValidateOnSave = "Tofu.ValidateOnSave"
        public static let tofuFormatOnSave = "Tofu.FormatOnSave"
        /// Prefix for per-tool path overrides: `Tools.Path.git`.
        public static let toolPathPrefix = "Tools.Path."
        public static let disabledLinters = "Lint.Disabled"
    }

    /// Defaults shared by `init` and the Restore Defaults buttons.
    public enum Default {
        public static let fontSize = 12.0
        public static let tabWidth = 2
        public static let fontSizeRange = 8.0...36.0
        public static let tabWidthRange = 1...8
    }

    @ObservationIgnored private let defaults: UserDefaults

    // MARK: Appearance

    /// The colour scheme for every window, chosen in Settings › General
    /// (ADR 0034). Light by default, the look Meridian always had; the app
    /// target pins `NSApp.appearance` to it, so it holds whatever the
    /// system's own light or dark setting is.
    public var theme: Theme { didSet { defaults.set(theme.rawValue, forKey: Key.theme) } }

    // MARK: General

    /// Post a notification when a long operation finishes while Meridian is
    /// in the background (plan, push, pull, fetch).
    public var notifyInBackground: Bool { didSet { defaults.set(notifyInBackground, forKey: Key.notifyInBackground) } }

    // MARK: Git

    /// Pull rebases local commits onto the upstream instead of refusing
    /// anything but a fast-forward (the default, which never makes a merge
    /// commit or rewrites commits behind the user's back).
    public var gitPullRebase: Bool { didSet { defaults.set(gitPullRebase, forKey: Key.gitPullRebase) } }

    // MARK: OpenTofu

    /// Run `tofu validate` in a configuration file's root after saving it
    /// (Phase 11). Off by default: validate needs `tofu init` and takes a
    /// moment on large roots.
    public var tofuValidateOnSave: Bool { didSet { defaults.set(tofuValidateOnSave, forKey: Key.tofuValidateOnSave) } }
    /// Run `.tf` and `.tofu` files through `tofu fmt` when saving (Phase
    /// 11). Off by default, so saving never rewrites more than was typed.
    public var tofuFormatOnSave: Bool { didSet { defaults.set(tofuFormatOnSave, forKey: Key.tofuFormatOnSave) } }

    // MARK: Editor

    /// Empty means the system monospaced font (SF Mono).
    public var editorFontName: String { didSet { defaults.set(editorFontName, forKey: Key.editorFontName) } }
    public var editorFontSize: Double {
        didSet { clamp(\.editorFontSize, Default.fontSizeRange, key: Key.editorFontSize) }
    }
    public var tabWidth: Int {
        didSet {
            let clamped = min(max(tabWidth, Default.tabWidthRange.lowerBound), Default.tabWidthRange.upperBound)
            if clamped != tabWidth { tabWidth = clamped } else { defaults.set(tabWidth, forKey: Key.tabWidth) }
        }
    }
    public var insertSpaces: Bool { didSet { defaults.set(insertSpaces, forKey: Key.insertSpaces) } }
    public var wrapLines: Bool { didSet { defaults.set(wrapLines, forKey: Key.wrapLines) } }
    public var showLineNumbers: Bool { didSet { defaults.set(showLineNumbers, forKey: Key.showLineNumbers) } }

    // MARK: Terminal

    /// Empty means the user's login shell. Applies to new terminal tabs.
    public var terminalShell: String { didSet { defaults.set(terminalShell, forKey: Key.terminalShell) } }
    /// Empty means the system monospaced font.
    public var terminalFontName: String { didSet { defaults.set(terminalFontName, forKey: Key.terminalFontName) } }
    public var terminalFontSize: Double {
        didSet { clamp(\.terminalFontSize, Default.fontSizeRange, key: Key.terminalFontSize) }
    }
    /// Replace the shell's prompt with a single `❯` in the accent colour
    /// (ADR 0036). On by default; off leaves the user's own prompt. Applies
    /// to new terminal tabs.
    public var terminalMinimalPrompt: Bool {
        didSet { defaults.set(terminalMinimalPrompt, forKey: Key.terminalMinimalPrompt) }
    }

    // MARK: Tools

    /// Explicit paths for tools, keyed by `Tool.name`; a missing or empty
    /// value means "find it on the search path". `Exec` follows these.
    public private(set) var toolPaths: [String: String]

    /// The override for `tool`, or "" when it is searched for.
    public func toolPath(_ tool: Tool) -> String {
        toolPaths[tool.name] ?? ""
    }

    /// Sets (or with "", clears) the override for `tool`.
    public func setToolPath(_ path: String, for tool: Tool) {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            toolPaths.removeValue(forKey: tool.name)
            defaults.removeObject(forKey: Key.toolPathPrefix + tool.name)
        } else {
            toolPaths[tool.name] = trimmed
            defaults.set(trimmed, forKey: Key.toolPathPrefix + tool.name)
        }
    }

    // MARK: Linters

    /// Linters (`Tool.linters`) the user turned off, by name. Every
    /// installed linter runs unless it is listed here (ADR 0031): a linter
    /// that isn't installed costs nothing.
    public private(set) var disabledLinters: Set<String>

    /// Whether `linter` checks files.
    public func lints(with linter: Tool) -> Bool {
        !disabledLinters.contains(linter.name)
    }

    /// Settings › Tools: turns a linter on or off.
    public func setLints(_ enabled: Bool, with linter: Tool) {
        if enabled { disabledLinters.remove(linter.name) } else { disabledLinters.insert(linter.name) }
        defaults.set(disabledLinters.sorted(), forKey: Key.disabledLinters)
    }

    // MARK: Lifecycle

    /// Loads every value from `defaults`, falling back to the built-in default.
    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        theme = defaults.string(forKey: Key.theme).flatMap(Theme.init(rawValue:)) ?? .light
        notifyInBackground = defaults.object(forKey: Key.notifyInBackground) as? Bool ?? true
        gitPullRebase = defaults.object(forKey: Key.gitPullRebase) as? Bool ?? false
        tofuValidateOnSave = defaults.object(forKey: Key.tofuValidateOnSave) as? Bool ?? false
        tofuFormatOnSave = defaults.object(forKey: Key.tofuFormatOnSave) as? Bool ?? false
        editorFontName = defaults.string(forKey: Key.editorFontName) ?? ""
        editorFontSize = defaults.object(forKey: Key.editorFontSize) as? Double ?? Default.fontSize
        tabWidth = defaults.object(forKey: Key.tabWidth) as? Int ?? Default.tabWidth
        insertSpaces = defaults.object(forKey: Key.insertSpaces) as? Bool ?? true
        wrapLines = defaults.object(forKey: Key.wrapLines) as? Bool ?? true
        showLineNumbers = defaults.object(forKey: Key.showLineNumbers) as? Bool ?? true
        terminalShell = defaults.string(forKey: Key.terminalShell) ?? ""
        terminalFontName = defaults.string(forKey: Key.terminalFontName) ?? ""
        terminalFontSize = defaults.object(forKey: Key.terminalFontSize) as? Double ?? Default.fontSize
        terminalMinimalPrompt = defaults.object(forKey: Key.terminalMinimalPrompt) as? Bool ?? true
        var paths: [String: String] = [:]
        for tool in Tool.all {
            if let path = defaults.string(forKey: Key.toolPathPrefix + tool.name), !path.isEmpty {
                paths[tool.name] = path
            }
        }
        toolPaths = paths
        disabledLinters = Set(defaults.stringArray(forKey: Key.disabledLinters) ?? [])
    }

    /// Settings › Editor › Restore Defaults.
    public func resetEditor() {
        editorFontName = ""
        editorFontSize = Default.fontSize
        tabWidth = Default.tabWidth
        insertSpaces = true
        wrapLines = true
        showLineNumbers = true
    }

    /// Settings › Terminal › Restore Defaults.
    public func resetTerminal() {
        terminalShell = ""
        terminalFontName = ""
        terminalFontSize = Default.fontSize
        terminalMinimalPrompt = true
    }

    /// Settings › Tools › Restore Defaults: search the path for every tool
    /// and turn every linter back on.
    public func resetTools() {
        for tool in Tool.all { setToolPath("", for: tool) }
        for linter in Tool.linters { setLints(true, with: linter) }
    }

    // MARK: Helpers

    /// Keeps a size inside `range` and persists it. Re-assigning a clamped
    /// value runs `didSet` again, which then saves it.
    private func clamp(_ keyPath: ReferenceWritableKeyPath<AppSettings, Double>, _ range: ClosedRange<Double>, key: String) {
        let value = self[keyPath: keyPath]
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        if clamped != value {
            self[keyPath: keyPath] = clamped
        } else {
            defaults.set(value, forKey: key)
        }
    }
}

// MARK: - Theme

extension AppSettings {
    /// Meridian's two colour schemes, both ayu (ADR 0034). The raw values
    /// are stored in UserDefaults and must never change.
    public enum Theme: String, CaseIterable, Identifiable, Sendable {
        /// Ayu Light, with Meridian's 0.987 grey background (ADR 0010).
        case light
        /// Ayu Dark.
        case dark

        public var id: String { rawValue }

        /// The name shown in Settings.
        public var title: String {
            switch self {
            case .light: "Light"
            case .dark: "Dark"
            }
        }
    }
}
