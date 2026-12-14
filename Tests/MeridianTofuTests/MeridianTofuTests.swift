import Foundation
import Testing
@testable import MeridianTofu

@Test func moduleLinks() {
    #expect(MeridianTofu.moduleName == "MeridianTofu")
}

@Suite struct TofuDetectionTests {
    private func folder(_ files: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for file in files {
            let url = root.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test func findsNestedConfiguration() throws {
        let root = try folder(["README.md", "envs/app/main.tf"])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(TofuDetection.containsConfiguration(in: root))
    }

    @Test func findsTofuFiles() throws {
        let root = try folder(["main.tofu"])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(TofuDetection.containsConfiguration(in: root))
    }

    @Test func ignoresModuleCachesAndOtherProjects() throws {
        let root = try folder(["src/app.swift", ".terraform/modules/vpc/main.tf", "node_modules/x/y.tf"])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!TofuDetection.containsConfiguration(in: root))
    }

    @Test func stopsBelowMaxDepth() throws {
        let deep = (0...TofuDetection.maxDepth).map { "d\($0)" }.joined(separator: "/") + "/main.tf"
        let root = try folder([deep])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!TofuDetection.containsConfiguration(in: root))
    }
}
