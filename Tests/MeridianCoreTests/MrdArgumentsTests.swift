import Testing
@testable import MeridianCore

@Suite struct MrdArgumentsTests {
    @Test func defaultsToCurrentDirectory() {
        #expect(MrdArguments.parse([]) == .open(path: ".", newWindow: false))
    }

    @Test func pathAndNewWindowInAnyOrder() {
        #expect(MrdArguments.parse(["~/infra"]) == .open(path: "~/infra", newWindow: false))
        #expect(MrdArguments.parse(["--new-window", "x"]) == .open(path: "x", newWindow: true))
        #expect(MrdArguments.parse(["x", "-n"]) == .open(path: "x", newWindow: true))
    }

    @Test func versionAndHelp() {
        #expect(MrdArguments.parse(["--version"]) == .version)
        #expect(MrdArguments.parse(["-v"]) == .version)
        #expect(MrdArguments.parse(["x", "--help"]) == .help)
    }

    @Test func doubleDashAllowsDashPaths() {
        #expect(MrdArguments.parse(["--", "-weird"]) == .open(path: "-weird", newWindow: false))
    }

    @Test func rejectsUnknownOptionsAndExtraPaths() {
        #expect(MrdArguments.parse(["--wait"]) == .invalid("unknown option: --wait"))
        #expect(MrdArguments.parse(["a", "b"]) == .invalid("only one path can be opened at a time"))
    }
}
