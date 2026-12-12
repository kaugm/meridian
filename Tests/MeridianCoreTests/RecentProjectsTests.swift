import Foundation
import Testing
@testable import MeridianCore

@Suite struct RecentProjectsTests {
    @Test func newestFirstWithoutDuplicates() {
        var recents = RecentProjects()
        recents.add("/a")
        recents.add("/b")
        recents.add("/a")
        #expect(recents.paths == ["/a", "/b"])
    }

    @Test func trimsToLimit() {
        var recents = RecentProjects()
        for i in 0..<(RecentProjects.limit + 5) { recents.add("/p\(i)") }
        #expect(recents.paths.count == RecentProjects.limit)
        #expect(recents.paths.first == "/p\(RecentProjects.limit + 4)")
    }

    @Test func initKeepsOrderAndDropsDuplicates() {
        #expect(RecentProjects(paths: ["/a", "/b", "/a"]).paths == ["/a", "/b"])
    }

    @Test func removeAndClear() {
        var recents = RecentProjects(paths: ["/a", "/b"])
        recents.remove("/a")
        #expect(recents.paths == ["/b"])
        recents.clear()
        #expect(recents.paths.isEmpty)
    }

    @Test func savesAndLoads() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("recents.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let recents = RecentProjects(paths: ["/a", "/b"])
        try recents.save(to: file)
        #expect(RecentProjects.load(from: file) == recents)
    }

    @Test func missingFileLoadsEmpty() {
        #expect(RecentProjects.load(from: URL(fileURLWithPath: "/nonexistent/recents.json")).paths.isEmpty)
    }
}
