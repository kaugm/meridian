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
        state.bottomPanelVisible = true
        state.bottomPanelHeight = 333
        state.awsProfile = "dev"
        try store.save(state)
        #expect(store.load(for: path) == state)
    }

    @Test func missingFileGivesDefaults() throws {
        let store = try temporaryStore()
        let state = store.load(for: "/nowhere/project")
        #expect(state == ProjectState(path: "/nowhere/project"))
    }

    @Test func olderOrNewerFilesStillDecode() throws {
        let json = #"{"path":"/p","sidebarMode":"someFutureMode","bottomPanelHeight":150}"#
        let state = try JSONDecoder().decode(ProjectState.self, from: Data(json.utf8))
        #expect(state.sidebarMode == .files)
        #expect(state.bottomPanelHeight == 150)
        #expect(state.sidebarVisible)
        #expect(state.awsProfile == nil)
    }
}
