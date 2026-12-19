import MeridianCore
import Testing
@testable import MeridianTofu

@Suite struct TofuCommandLineTests {
    @Test func outputCommandsAlsoSearchOutputs() {
        #expect(TofuCommandLine("aws_vpc")?.stateQuery == "aws_vpc")
        #expect(TofuCommandLine("output")?.stateQuery == "output.")
        #expect(TofuCommandLine("output vpc_id")?.stateQuery == "output.vpc_id")
        #expect(TofuCommandLine("output -json")?.stateQuery == nil)
        #expect(TofuCommandLine("plan")?.stateQuery == nil)
    }

    @Test func bareCommandsOpenTheirViews() {
        #expect(TofuCommandLine("plan") == .plan)
        #expect(TofuCommandLine("tofu validate") == .validate)
        #expect(TofuCommandLine("fmt") == .format)
        #expect(TofuCommandLine("init") == .initialize)
    }

    @Test func otherCommandsRunInATerminal() {
        #expect(TofuCommandLine("plan -target=aws_vpc.main") == .run(["plan", "-target=aws_vpc.main"]))
        #expect(TofuCommandLine("state list") == .run(["state", "list"]))
        #expect(TofuCommandLine("-chdir=envs/prod output") == .run(["-chdir=envs/prod", "output"]))
        #expect(TofuCommandLine("workspace list") == .run(["workspace", "list"]))
    }

    @Test func resourcesSearchTheState() {
        #expect(TofuCommandLine("aws_vpc.main") == .searchState("aws_vpc.main"))
        #expect(TofuCommandLine(" aws_vpc ") == .searchState("aws_vpc"))
        #expect(TofuCommandLine("cidr_block=10.0.0.0/16") == .searchState("cidr_block=10.0.0.0/16"))
        #expect(TofuCommandLine("") == nil)
    }

    /// `% apply` is read as a command, so the guard refuses it rather
    /// than it searching the state.
    @Test func changingCommandsAreCommandsTheGuardRefuses() throws {
        for text in ["apply", "destroy -auto-approve", "-chdir=x apply"] {
            guard case .run(let arguments) = TofuCommandLine(text) else {
                Issue.record("\(text) isn't a command")
                continue
            }
            #expect(CommandGuard.refusal(command: ["tofu"] + arguments) != nil)
        }
    }
}
