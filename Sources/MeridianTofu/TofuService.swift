import Foundation
import MeridianCore
import MeridianFormats

/// Runs tofu for one window (Phases 10 and 11, ADR 0004): workspaces,
/// state, validate, fmt and plan.
///
/// Every command goes through `Exec` with the context it is given, so the
/// window's AWS profile applies and, for state reads, the viewed workspace
/// (`TF_WORKSPACE`). Workspace listing and selection drop `TF_WORKSPACE`,
/// since tofu reports and refuses to change an overridden workspace. Never
/// runs `apply`, `destroy` or anything else that changes infrastructure
/// (`Exec` refuses them anyway, `CommandGuard`); `tofu init` runs in a
/// terminal tab, where its prompts can be answered.
public actor TofuService {
    private let exec: Exec

    public init(exec: Exec = .shared) {
        self.exec = exec
    }

    // MARK: Workspaces

    /// `tofu workspace list` in `root`, without `TF_WORKSPACE`.
    public func workspaces(in root: URL, context: ExecutionContext) async throws(ExecError) -> TofuWorkspaces {
        let result = try await run(["workspace", "list"], in: root, context: Self.folderContext(context))
        return TofuWorkspaces.parse(result.output)
    }

    /// `tofu workspace select`: changes the folder's workspace, for every
    /// shell in it. The app asks before calling this.
    public func selectWorkspace(_ name: String, in root: URL, context: ExecutionContext) async throws(ExecError) {
        try await run(["workspace", "select", name], in: root, context: Self.folderContext(context))
    }

    /// `tofu workspace new`, which also selects the new workspace for the
    /// folder; the folder's previous selection is put back, so creating
    /// one changes nothing but the list.
    public func createWorkspace(_ name: String, in root: URL, context: ExecutionContext) async throws(ExecError) {
        let folder = Self.folderContext(context)
        let previous = TofuWorkspaces.selected(in: root)
        try await run(["workspace", "new", name], in: root, context: folder)
        if previous != name {
            try await run(["workspace", "select", previous], in: root, context: folder)
        }
    }

    /// `tofu workspace delete` (never `-force`: tofu refuses a workspace
    /// that still tracks resources, and says so).
    public func deleteWorkspace(_ name: String, in root: URL, context: ExecutionContext) async throws(ExecError) {
        try await run(["workspace", "delete", name], in: root, context: Self.folderContext(context))
    }

    // MARK: State

    /// How long a state read may take: remote backends with large states
    /// are slow, and the user can cancel.
    public static let stateTimeout: Duration = .seconds(600)

    /// Reads the state of `root` in the context's workspace: `tofu show
    /// -json`, parsed and indexed. If that output can't be used it falls
    /// back to `tofu state list` (addresses only). A failure that asks for
    /// `tofu init` is thrown as is, for the caller to recognize.
    public func loadState(in root: URL, context: ExecutionContext) async throws(ExecError) -> TofuState {
        let result = try await run(["show", "-json"], in: root, context: context,
                                   options: ExecOptions(timeout: Self.stateTimeout))
        if Task.isCancelled { throw .cancelled }
        let bytes = [UInt8](result.stdout)
        if let document = try? JSONDocument(bytes: bytes), let state = try? TofuState(showJSON: document) {
            return state
        }
        let list = try await run(["state", "list"], in: root, context: context,
                                 options: ExecOptions(timeout: Self.stateTimeout))
        return TofuState(addresses: TofuStateList.parse(list.output))
    }

    /// `tofu state show <address>`: one resource as text, for states read
    /// through `tofu state list`. tofu itself hides sensitive values there.
    public func showResource(_ address: String, in root: URL, context: ExecutionContext) async throws(ExecError) -> String {
        let result = try await run(["state", "show", address], in: root, context: context,
                                   options: ExecOptions(timeout: Self.stateTimeout))
        return TofuOutput.plain(result.output)
    }

    // MARK: Validate and fmt

    /// `tofu validate -json` in `root`. tofu exits 1 when the
    /// configuration is invalid, which is an answer, not a failure; a
    /// failure is output that isn't the JSON report (init needed, say).
    public func validate(in root: URL, context: ExecutionContext) async throws(ExecError) -> TofuValidation {
        let result = try await run(["validate", "-json"], in: root, context: context,
                                   options: ExecOptions(timeout: .seconds(300), throwsOnFailure: false))
        if let validation = TofuValidation(json: result.stdout) { return validation }
        throw .failed(result)
    }

    /// `tofu fmt -check -diff -recursive` in `root`: what formatting would
    /// change, without changing it. tofu exits 3 when files need it.
    public func fmtCheck(in root: URL, context: ExecutionContext) async throws(ExecError) -> TofuFmtCheck {
        let result = try await run(["fmt", "-check", "-diff", "-recursive"], in: root, context: context,
                                   options: ExecOptions(throwsOnFailure: false))
        let check = TofuFmtCheck(output: result.output)
        if result.succeeded || (result.exitCode == 3 && !check.isFormatted) { return check }
        throw .failed(result)
    }

    /// `tofu fmt -recursive` in `root`: formats the files `fmtCheck`
    /// listed. The app asks first. Returns the paths tofu rewrote.
    @discardableResult
    public func fmt(in root: URL, context: ExecutionContext) async throws(ExecError) -> [String] {
        let result = try await run(["fmt", "-recursive"], in: root, context: context)
        return result.output.split(whereSeparator: \.isNewline).map(String.init)
    }

    /// `tofu fmt -`: `text` formatted, for Format Document and format on
    /// save in the editor, which keep the result as an undoable edit.
    public func fmt(text: String, in folder: URL, context: ExecutionContext) async throws(ExecError) -> String {
        let result = try await run(["fmt", "-"], in: folder, context: context,
                                   options: ExecOptions(timeout: .seconds(30), input: Data(text.utf8)))
        return result.output
    }

    // MARK: Plan

    /// How long a stopped plan gets after SIGINT to release its lock
    /// before SIGTERM.
    public static let planInterruptGrace: Duration = .seconds(10)

    /// `tofu plan -out=<planFile> -input=false` and the request's options,
    /// with tofu's coloured output line by line. Cancelling the consuming
    /// task sends SIGINT, then SIGTERM (`planInterruptGrace`).
    public nonisolated func plan(_ request: TofuPlanRequest, planFile: URL, in root: URL,
                                 context: ExecutionContext) -> AsyncThrowingStream<OutputLine, any Error> {
        exec.stream("tofu", request.arguments(planFile: planFile), in: root, context: context,
                    options: ExecOptions(timeout: nil, interruptGrace: Self.planInterruptGrace))
    }

    /// `tofu show -json <planFile>`, parsed.
    public func showPlan(_ planFile: URL, in root: URL, context: ExecutionContext) async throws(ExecError) -> TofuPlan {
        let result = try await run(["show", "-json", planFile.path], in: root, context: context,
                                   options: ExecOptions(timeout: Self.stateTimeout))
        do {
            return try TofuPlan(data: result.stdout)
        } catch {
            throw .failed(ExecResult(command: result.command, exitCode: 1, stdout: result.stdout,
                                     stderr: "tofu show -json didn’t return a plan.", duration: result.duration))
        }
    }

    // MARK: Running

    /// The context for commands about the folder itself: the window's AWS
    /// profile, without the viewed workspace.
    public static func folderContext(_ context: ExecutionContext) -> ExecutionContext {
        ExecutionContext(awsProfile: context.awsProfile)
    }

    /// Runs `tofu <arguments> -no-color`. `Exec` gives it no terminal, so
    /// a prompt fails at once instead of waiting.
    @discardableResult
    private func run(_ arguments: [String], in root: URL, context: ExecutionContext,
                     options: ExecOptions = ExecOptions()) async throws(ExecError) -> ExecResult {
        var arguments = arguments
        // `state show <address>`, `show -json <plan>`, `fmt -`: flags go
        // before the operand.
        let insertAt = arguments.first == "state" && arguments.count > 2 ? 2
            : (arguments.first == "show" && arguments.count > 2) || arguments.last == "-" ? arguments.count - 1
            : arguments.count
        arguments.insert("-no-color", at: insertAt)
        return try await exec.run("tofu", arguments, in: root, context: context, options: options)
    }
}
