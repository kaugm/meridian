import Foundation
import Testing
@testable import MeridianCore

@Suite struct ProjectConfigTests {
    @Test func parsesFullSchema() {
        let (config, problems) = ProjectConfig.parse("""
            version = 1

            [aws]
            profile = "prod-admin"

            [tofu]
            roots = ["envs/prod", "envs/staging"]

            [files]
            exclude = ["node_modules", ".terraform"]
            """)
        #expect(problems.isEmpty)
        #expect(config == ProjectConfig(
            awsProfile: "prod-admin",
            tofuRoots: ["envs/prod", "envs/staging"],
            filesExclude: ["node_modules", ".terraform"]
        ))
    }

    @Test func everyTableIsOptional() {
        let (config, problems) = ProjectConfig.parse("[aws]\nprofile = 'dev'\n")
        #expect(problems.isEmpty)
        #expect(config.awsProfile == "dev")
        #expect(config.tofuRoots.isEmpty)
        #expect(config.filesExclude.isEmpty)
    }

    @Test func emptyFileIsEmptyConfig() {
        let (config, problems) = ProjectConfig.parse("")
        #expect(config == .empty)
        #expect(problems.isEmpty)
    }

    @Test func syntaxErrorReportsLine() {
        let (config, problems) = ProjectConfig.parse("[aws]\nprofile = \"dev\"\n[tofu\nroots = []\n")
        #expect(config == .empty)
        #expect(problems.count == 1)
        #expect(problems.first?.severity == .error)
        #expect(problems.first?.line == 3)
        #expect(problems.first?.message.hasPrefix("(Line") == false)
    }

    @Test func typeMismatchReportsLine() {
        let (config, problems) = ProjectConfig.parse("\n[aws]\nprofile = 42\n")
        #expect(config == .empty)
        #expect(problems.first?.line == 3)
        #expect(problems.first?.description.hasPrefix("Line 3: ") == true)
    }

    @Test func unknownKeysWarnWithLines() {
        let (config, problems) = ProjectConfig.parse("""
            [aws]
            profle = "typo"

            [extras]
            x = 1
            """)
        #expect(config.awsProfile == nil)
        #expect(problems.allSatisfy { $0.severity == .warning })
        #expect(problems.map(\.line) == [4, 2])
        #expect(problems.contains { $0.message.contains("profle") && $0.message.contains("[aws]") })
    }

    @Test func newerSchemaVersionIsAnError() {
        let (config, problems) = ProjectConfig.parse("version = 2\n[aws]\nprofile = 'x'\n")
        #expect(config == .empty)
        #expect(problems.first?.severity == .error)
        #expect(problems.first?.line == 1)
    }

    @Test func loadsFromProjectFolder() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let missing = ProjectConfig.load(projectRoot: dir)
        #expect(!missing.exists)
        #expect(missing.problems.isEmpty)

        try Data("[files]\nexclude = ['dist']\n".utf8).write(to: dir.appendingPathComponent(ProjectConfig.fileName))
        let loaded = ProjectConfig.load(projectRoot: dir)
        #expect(loaded.exists)
        #expect(loaded.config.filesExclude == ["dist"])
    }
}
