import Foundation
import Testing
@testable import MeridianCore

@Suite struct ProjectStateTests {
    private func temporaryStore() throws -> ProjectStateStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return ProjectStateStore(directory: dir)
    }

    @Test func keyIsStableAndCanonical() {
        let key = ProjectStateStore.key(for: "/tmp/../tmp/project")
        #expect(key == ProjectStateStore.key(for: ProjectRef.canonicalPath("/tmp/project")))
        #expect(key.count == 32)
        #expect(key != ProjectStateStore.key(for: "/tmp/other"))
    }

    @Test func roundTrips() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let path = ProjectRef.canonicalPath(NSTemporaryDirectory())
        var state = ProjectState(path: path)
        state.sidebarMode = .tofu
        state.sidebarVisible = false
        state.terminalVisible = true
        state.paneWidth = 333
        state.terminalFraction = 0.55
        state.awsProfile = "dev"
        state.openFiles = ["main.tf", "/etc/hosts"]
        state.selectedFile = "main.tf"
        state.tofuWorkspaces = ["envs/prod": "staging", "": "qa"]
        state.tofuRoot = "envs/prod"
        try store.save(state)
        #expect(store.load(for: path) == state)
    }

    /// Before Phase 10 the window viewed one workspace for every root; it
    /// named no root, so it is dropped rather than guessed at.
    @Test func dropsTheWindowWideWorkspace() throws {
        let json = #"{"path":"/p","tofuWorkspace":"staging"}"#
        let state = try JSONDecoder().decode(ProjectState.self, from: Data(json.utf8))
        #expect(state.tofuWorkspaces.isEmpty)
        #expect(state.tofuRoot == nil)
    }

    @Test func missingFileGivesDefaults() throws {
        let store = try temporaryStore()
        let state = store.load(for: "/nowhere/project")
        #expect(state == ProjectState(path: "/nowhere/project"))
    }

    @Test func olderOrNewerFilesStillDecode() throws {
        let json = #"{"path":"/p","sidebarMode":"someFutureMode","paneWidth":150}"#
        let state = try JSONDecoder().decode(ProjectState.self, from: Data(json.utf8))
        #expect(state.sidebarMode == .files)
        #expect(state.paneWidth == 150)
        #expect(state.sidebarVisible)
        #expect(state.awsProfile == nil)
        #expect(state.openFiles.isEmpty)
        #expect(state.selectedFile == nil)
    }

    /// The AWS mode is gone (ADR 0017); a window saved on it opens on Files.
    @Test func removedAWSModeFallsBackToFiles() throws {
        let json = #"{"path":"/p","sidebarMode":"aws","sidebarVisible":true}"#
        let state = try JSONDecoder().decode(ProjectState.self, from: Data(json.utf8))
        #expect(state.sidebarMode == .files)
        #expect(state.sidebarVisible)
    }

    @Test func bottomPanelVisibilityCarriesOverToTerminal() throws {
        let json = #"{"path":"/p","bottomPanelVisible":true,"bottomPanelHeight":150}"#
        let state = try JSONDecoder().decode(ProjectState.self, from: Data(json.utf8))
        #expect(state.terminalVisible)
        #expect(state.sidebarVisible)
        #expect(state.paneWidth == ProjectState.defaultPaneWidth)
    }

    /// The mode's content and the terminal share the pane (ADR 0036).
    @Test func terminalAndModeShowTogether() throws {
        let json = #"{"path":"/p","sidebarVisible":true,"terminalVisible":true,"terminalFraction":0.3}"#
        let state = try JSONDecoder().decode(ProjectState.self, from: Data(json.utf8))
        #expect(state.terminalVisible)
        #expect(state.sidebarVisible)
        #expect(state.terminalFraction == 0.3)
        #expect(ProjectState(path: "/p", terminalVisible: true).sidebarVisible)
    }

    @Test func terminalFractionIsClamped() throws {
        let json = #"{"path":"/p","terminalFraction":2}"#
        let state = try JSONDecoder().decode(ProjectState.self, from: Data(json.utf8))
        #expect(state.terminalFraction == ProjectState.terminalFractionRange.upperBound)
        let missing = try JSONDecoder().decode(ProjectState.self, from: Data(#"{"path":"/p"}"#.utf8))
        #expect(missing.terminalFraction == ProjectState.defaultTerminalFraction)
    }

    @Test func terminalWidthBecomesThePaneWidth() throws {
        let json = #"{"path":"/p","sidebarWidth":240,"terminalWidth":420}"#
        let state = try JSONDecoder().decode(ProjectState.self, from: Data(json.utf8))
        #expect(state.paneWidth == 420)
    }
}
