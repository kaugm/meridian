import Foundation
import Testing
@testable import MeridianCore

@Suite struct ProjectRefTests {
    @Test func canonicalizesRelativeAndDotPaths() {
        #expect(ProjectRef.canonicalPath("a/./b/../c", relativeTo: "/usr") == "/usr/a/c")
        #expect(ProjectRef.canonicalPath(".", relativeTo: "/usr/bin") == "/usr/bin")
        #expect(ProjectRef.canonicalPath("/usr/bin/") == "/usr/bin")
        #expect(ProjectRef.canonicalPath("/") == "/")
    }

    @Test func expandsTilde() {
        #expect(ProjectRef.canonicalPath("~") == ProjectRef.canonicalPath(NSHomeDirectory()))
    }

    @Test func resolvesSymlinks() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let real = dir.appendingPathComponent("real")
        let link = dir.appendingPathComponent("link")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(ProjectRef(path: link.path) == ProjectRef(path: real.path))
    }

    @Test func instanceDistinguishesWindows() {
        #expect(ProjectRef(path: "/usr") != ProjectRef(path: "/usr", instance: 1))
    }

    @Test func nameAndDisplayPath() {
        #expect(ProjectRef(path: "/usr/bin").name == "bin")
        #expect(ProjectRef(path: "/").name == "/")
        #expect(ProjectRef.abbreviate("/Users/me/dev/x", home: "/Users/me") == "~/dev/x")
        #expect(ProjectRef.abbreviate("/Users/me", home: "/Users/me") == "~")
        #expect(ProjectRef.abbreviate("/Users/meow", home: "/Users/me") == "/Users/meow")
    }

    @Test func roundTripsThroughCodable() throws {
        let ref = ProjectRef(path: "/usr", instance: 2)
        let decoded = try JSONDecoder().decode(ProjectRef.self, from: JSONEncoder().encode(ref))
        #expect(decoded == ref)
    }
}
