import Testing
@testable import MeridianCore

@Suite struct CommandPaletteTests {
    @Test func prefixesPickTheMode() {
        let cases: [(String, PaletteMode, String)] = [
            ("aws_vpc", .text, "aws_vpc"),
            ("@main.tf", .findFile, "main.tf"),
            ("@ envs/prod/main", .findFile, "envs/prod/main"),
            ("@", .findFile, ""),
            ("> new folder", .commands, "new folder"),
            (">new", .commands, "new"),
            ("# add .", .git, "add ."),
            ("/envs/prod/main", .files, "envs/prod/main"),
            (":12:5", .goTo, "12:5"),
            ("$ ls -la", .terminal, "ls -la"),
            ("~wrap", .settings, "wrap"),
            ("% aws_vpc.main", .tofu, "aws_vpc.main"),
            ("", .text, ""),
        ]
        for (text, mode, argument) in cases {
            let input = PaletteInput(text)
            #expect(input.mode == mode, "\(text)")
            #expect(input.argument == argument, "\(text)")
        }
    }

    @Test func aLeadingSpaceEscapesAPrefix() {
        let input = PaletteInput(" #include")
        #expect(input.mode == .text)
        #expect(input.argument == "#include")
        // A space before ordinary text is kept: it is part of the search.
        #expect(PaletteInput(" vpc").argument == " vpc")
    }

    /// Any other prefix can be typed after `>`.
    @Test func aPrefixAfterCommandsTakesOver() {
        #expect(PaletteInput(">:git") == PaletteInput(":git"))
        #expect(PaletteInput(">/vpc => net") == PaletteInput("/vpc => net"))
        #expect(PaletteInput(">>new").mode == .commands)
        #expect(PaletteInput(">>new").argument == "new")
        #expect(PaletteInput(">").mode == .commands)
    }

    @Test func anArrowSplitsSearchFromReplacement() {
        func parse(_ text: String) -> [String?] {
            let replace = PaletteReplacement(text)
            return [replace.find, replace.replacement]
        }
        #expect(parse("authToken") == ["authToken", nil])
        #expect(parse("authToken => sessionToken") == ["authToken", "sessionToken"])
        #expect(parse("two words  =>  three more words ") == ["two words", "three more words"])
        // Nothing typed after it yet, with or without the space.
        #expect(parse("authToken =>") == ["authToken", ""])
        #expect(parse("authToken => ") == ["authToken", ""])
        // Only the first arrow counts, and only between spaces.
        #expect(parse("a => b => c") == ["a", "b => c"])
        #expect(parse("a=>b") == ["a=>b", nil])
        #expect(parse("a=>b => c") == ["a=>b", "c"])
        // There must be something to find.
        #expect(parse(" => b") == ["=> b", nil])
        #expect(parse("x \\=> y => z") == ["x => y", "z"])
    }

    @Test func viewsMatchByTheirStart() {
        #expect(PaletteView.matching("") == [.tree, .term, .git, .tofu])
        #expect(PaletteView.matching("t") == [.tree, .term, .tofu])
        #expect(PaletteView.matching(" GIT ") == [.git])
        #expect(PaletteView.matching("x").isEmpty)
    }

    @Test func textForAModeKeepsTheArgument() {
        #expect(PaletteInput.text(.files, argument: "vpc") == "/vpc")
        #expect(PaletteInput.text(.findFile, argument: "vpc") == "@vpc")
        #expect(PaletteInput.text(.text, argument: "vpc") == "vpc")
        #expect(PaletteInput.text(.text, argument: "#include") == " #include")
        for mode in PaletteMode.allCases {
            let input = PaletteInput(PaletteInput.text(mode, argument: "abc"))
            #expect(input == PaletteInput(mode: mode, argument: "abc"))
        }
    }

    @Test func everyPrefixIsDistinct() {
        let prefixes = PaletteMode.allCases.compactMap(\.prefix)
        #expect(Set(prefixes).count == prefixes.count)
        #expect(prefixes.count == PaletteMode.allCases.count - 1)
    }

    @Test func linePositions() {
        #expect(LinePosition("12") == LinePosition(line: 12, column: nil))
        #expect(LinePosition("12:5") == LinePosition(line: 12, column: 5))
        #expect(LinePosition(" :12:5 ") == LinePosition(line: 12, column: 5))
        for bad in ["", "0", "-3", "a", "12:", "12:0", "1:2:3", "12 5"] {
            #expect(LinePosition(bad) == nil, "\(bad)")
        }
    }

    @Test func wordsMatchInAnyOrder() throws {
        let match = try #require(PaletteMatch.match("new folder", in: "New Folder…"))
        #expect(match.positions == Array(0...2) + Array(4...9))
        #expect(PaletteMatch.match("folder new", in: "New Folder…") != nil)
        #expect(PaletteMatch.match("new zebra", in: "New Folder…") == nil)
        #expect(PaletteMatch.match("", in: "Push")?.score == 0)
        let exact = try #require(PaletteMatch.match("push", in: "Push"))
        let loose = try #require(PaletteMatch.match("push", in: "Cancel Fetch, Pull or Push"))
        #expect(exact.score >= loose.score)
    }

    @Test func shellWords() {
        #expect(ShellWords.split("commit -m \"fix the vpc\"") == ["commit", "-m", "fix the vpc"])
        #expect(ShellWords.split("echo 'a \"b\" $c'") == ["echo", "a \"b\" $c"])
        #expect(ShellWords.split("a\\ b  c") == ["a b", "c"])
        #expect(ShellWords.split("say \"x\\\"y\"") == ["say", "x\"y"])
        #expect(ShellWords.split("\"\"") == [""])
        #expect(ShellWords.split("  ") == [])
        #expect(ShellWords.split("open \"unclosed") == ["open", "unclosed"])
    }
}

extension PaletteInput {
    init(mode: PaletteMode, argument: String) {
        self.init(PaletteInput.text(mode, argument: argument))
    }
}
