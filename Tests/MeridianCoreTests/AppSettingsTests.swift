import Foundation
import Testing
@testable import MeridianCore

@MainActor
@Suite struct AppSettingsTests {
    private let suite = "dev.meridian.tests.\(UUID().uuidString)"

    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: suite)!
    }

    @Test func writesThroughAndReloads() {
        let defaults = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        settings.editorFontSize = 15
        settings.wrapLines = false
        settings.terminalShell = "/bin/bash"

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.editorFontSize == 15)
        #expect(!reloaded.wrapLines)
        #expect(reloaded.terminalShell == "/bin/bash")
    }

    @Test func themeDefaultsToLightAndPersists() {
        let defaults = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.theme == .light)
        settings.theme = .dark
        #expect(AppSettings(defaults: defaults).theme == .dark)

        defaults.set("sepia", forKey: AppSettings.Key.theme)
        #expect(AppSettings(defaults: defaults).theme == .light)
    }

    @Test func clampsSizes() {
        let defaults = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        settings.editorFontSize = 200
        settings.tabWidth = 0
        #expect(settings.editorFontSize == AppSettings.Default.fontSizeRange.upperBound)
        #expect(settings.tabWidth == 1)
        #expect(AppSettings(defaults: defaults).editorFontSize == AppSettings.Default.fontSizeRange.upperBound)
    }

    @Test func toolPathsPersistAndClear() {
        let defaults = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        settings.setToolPath("  /opt/bin/tofu ", for: .tofu)
        #expect(AppSettings(defaults: defaults).toolPaths == ["tofu": "/opt/bin/tofu"])

        settings.resetTools()
        #expect(AppSettings(defaults: defaults).toolPaths.isEmpty)
    }

    @Test func lintersAreOnUntilTurnedOff() {
        let defaults = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        #expect(Tool.linters.allSatisfy(settings.lints(with:)))
        settings.setLints(false, with: .eslint)
        let reloaded = AppSettings(defaults: defaults)
        #expect(!reloaded.lints(with: .eslint))
        #expect(reloaded.lints(with: .ruff))

        settings.resetTools()
        #expect(AppSettings(defaults: defaults).lints(with: .eslint))
    }
}
