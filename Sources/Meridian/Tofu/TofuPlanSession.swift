import AppKit
import MeridianCore
import MeridianTofu
import Observation
import os

/// One plan, from its options to its structured view (Phase 11, ADR 0029).
///
/// The Plan popup edits the options (root, refresh-only, destroy, targets,
/// var files; the workspace is the window's, from `TofuStore`), then runs
/// `tofu plan -out=<file> -input=false` through `Exec` with its output
/// streamed into the editor area in tofu's colours (ADR 0046). Cancel
/// sends SIGINT, then SIGTERM. A finished plan is read with `tofu show
/// -json` and its changes take the output's place. The plan file lives in
/// the window's private plan folder until the window closes; *Save Plan…* copies it out, and only then does
/// *Copy Apply Command* have a file to name. Nothing here applies.
@MainActor @Observable final class TofuPlanSession: Identifiable {
    private static let log = Logger(subsystem: "dev.meridian.app", category: "tofu")
    /// Lines of output kept; a refresh of thousands of resources writes a
    /// line each, and the view only needs the recent ones and the errors.
    static let outputLimit = 20_000

    enum Phase: Equatable {
        case configuring
        case running(since: Date)
        /// `tofu plan` finished; `tofu show -json` is reading the file.
        case reading
        case ready
        case failed(String)
        case cancelled
    }

    /// One line of output, in coloured runs.
    struct Line: Identifiable {
        let id: Int
        let runs: [ANSIText.Run]
        let isError: Bool
    }

    let id = UUID()
    private(set) var phase: Phase = .configuring
    // Options (the popup's form).
    var root: TofuRoot {
        didSet { if root != oldValue { rootChanged() } }
    }
    var refreshOnly = false {
        didSet { if refreshOnly { destroy = false } }
    }
    var destroy = false {
        didSet { if destroy { refreshOnly = false } }
    }
    /// `-target` addresses, one per line.
    var targetsText = ""
    private(set) var varFiles: [TofuVarFile] = []
    var chosenVarFiles: Set<String> = []
    /// What ran, fixed when it started.
    private(set) var request = TofuPlanRequest()
    private(set) var workspace: String
    private(set) var viewsWorkspace = false

    // Running and results.
    private(set) var lines: [Line] = []
    private(set) var isStopping = false
    private(set) var plan: TofuPlan?
    private(set) var error: ExecError?
    private(set) var duration: Duration?
    /// Where *Save Plan…* put the file.
    private(set) var savedURL: URL?
    /// Show tofu's output in place of a finished plan's changes.
    var showsOutput = false
    /// tofu asked for `tofu init`.
    private(set) var needsInit = false

    @ObservationIgnored private weak var store: TofuStore?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var planFile: URL?
    @ObservationIgnored private var style = ANSIText.Style.plain
    @ObservationIgnored private var errorStyle = ANSIText.Style.plain
    @ObservationIgnored private var lineCount = 0
    @ObservationIgnored private var pending: [Line] = []
    @ObservationIgnored private var flushTask: Task<Void, Never>?

    init(root: TofuRoot, store: TofuStore) {
        self.root = root
        self.store = store
        workspace = store.workspace(of: root)
        viewsWorkspace = store.viewed[root.path] != nil
        rootChanged()
    }

    // MARK: Options

    private func rootChanged() {
        if let store {
            workspace = store.workspace(of: root)
            viewsWorkspace = store.viewed[root.path] != nil
        }
        let url = root.url
        varFiles = TofuVarFile.find(in: url)
        chosenVarFiles = chosenVarFiles.filter { path in varFiles.contains { $0.path == path } }
    }

    /// The request the form describes now.
    var draft: TofuPlanRequest {
        TofuPlanRequest(refreshOnly: refreshOnly, destroy: destroy,
                        targets: targetsText.split(whereSeparator: \.isNewline).map(String.init),
                        varFiles: varFiles.filter { !$0.isAutomatic && chosenVarFiles.contains($0.path) }.map(\.path))
    }

    var isRunning: Bool {
        switch phase {
        case .running, .reading: true
        default: false
        }
    }

    var isFinished: Bool {
        switch phase {
        case .ready, .failed, .cancelled: true
        default: false
        }
    }

    // MARK: Running

    /// Starts `tofu plan` with the form's options: Plan in the popup
    /// (`TofuStore.runPlanDraft`), or Retry after a failure.
    func run() {
        guard let store, !isRunning, draft.problem == nil else { return }
        let planFile: URL
        do {
            planFile = try store.newPlanFile()
        } catch {
            phase = .failed("Couldn’t make a folder for the plan: \(error.localizedDescription)")
            return
        }
        self.planFile = planFile
        request = draft
        rootChanged()
        lines = []
        lineCount = 0
        style = .plain
        errorStyle = .plain
        plan = nil
        error = nil
        savedURL = nil
        needsInit = false
        showsOutput = false
        isStopping = false
        let started = Date.now
        phase = .running(since: started)
        let context = store.context(for: root)
        let stream = store.service.plan(request, planFile: planFile, in: root.url, context: context)
        let root = root
        let clock = ContinuousClock()
        let start = clock.now
        task = Task { [weak self] in
            do {
                for try await line in stream {
                    self?.append(line)
                }
                guard let self else { return }
                self.flush()
                self.duration = clock.now - start
                // A cancelled consumer ends the stream without an error.
                if Task.isCancelled {
                    self.finish(with: .cancelled)
                    return
                }
                await self.read(planFile, in: root, context: context)
            } catch {
                guard let self else { return }
                self.flush()
                self.duration = clock.now - start
                self.finish(with: error as? ExecError ?? .launchFailed(command: ["tofu", "plan"],
                                                                     reason: error.localizedDescription))
            }
        }
    }

    /// Cancel: SIGINT, so tofu stops cleanly and releases its lock; SIGTERM
    /// follows if it hasn't stopped (`TofuService.planInterruptGrace`).
    func cancel() {
        guard isRunning, !isStopping else { return }
        isStopping = true
        task?.cancel()
    }

    /// Adds a line of output. Lines are shown in batches, at most ten
    /// times a second, so a refresh writing thousands of lines doesn't
    /// redraw the view for each.
    private func append(_ line: OutputLine) {
        lineCount += 1
        let runs: [ANSIText.Run]
        let isError: Bool
        switch line {
        case .stdout(let text):
            runs = ANSIText.parse(text, style: &style)
            isError = false
        case .stderr(let text):
            runs = ANSIText.parse(text, style: &errorStyle)
            isError = true
        }
        pending.append(Line(id: lineCount, runs: runs, isError: isError))
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            self?.flush()
        }
    }

    private func flush() {
        flushTask?.cancel()
        flushTask = nil
        guard !pending.isEmpty else { return }
        var all = lines + pending
        pending = []
        if all.count > Self.outputLimit { all.removeFirst(all.count - Self.outputLimit) }
        lines = all
    }

    /// Reads the finished plan with `tofu show -json`.
    private func read(_ planFile: URL, in root: TofuRoot, context: ExecutionContext) async {
        guard let store else { return }
        phase = .reading
        do throws(ExecError) {
            let plan = try await store.service.showPlan(planFile, in: root.url, context: context)
            self.plan = plan
            phase = .ready
            Self.log.debug("plan of \(root.path, privacy: .public): \(plan.summary.compact, privacy: .public)")
            store.planFinished(self)
        } catch {
            finish(with: error)
        }
    }

    private func finish(with error: ExecError) {
        if case .cancelled = error {
            phase = .cancelled
            isStopping = false
            store?.planFinished(self)
            return
        }
        self.error = error
        if let needed = TofuInitStatus.fromFailure(error.details + "\n" + plainOutput(last: 40)) {
            needsInit = true
            store?.update(root) { $0.initStatus = needed }
        }
        phase = .failed(error.summary)
        store?.planFinished(self)
    }

    /// The last lines of output without colours, to recognize errors.
    func plainOutput(last count: Int) -> String {
        lines.suffix(count).map { $0.runs.map(\.text).joined() }.joined(separator: "\n")
    }

    /// All the output without colours, for Copy Output.
    var plainOutput: String {
        lines.map { $0.runs.map(\.text).joined() }.joined(separator: "\n")
    }

    // MARK: Hand-off

    /// Save Plan…: copies the plan file where the user chooses. Plan files
    /// hold sensitive values in plain text, which the panel says.
    func save(in window: NSWindow?) {
        guard let planFile, phase == .ready else { return }
        let panel = NSSavePanel()
        panel.title = "Save Plan"
        panel.message = "A plan file holds the values it plans, sensitive ones included, in plain text."
        panel.directoryURL = savedURL?.deletingLastPathComponent() ?? root.url
        panel.nameFieldStringValue = savedURL?.lastPathComponent ?? Self.suggestedName(root: root, workspace: workspace)
        panel.canCreateDirectories = true
        let handler: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            do {
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
                try FileManager.default.copyItem(at: planFile, to: url)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                self.savedURL = url
            } catch {
                let alert = NSAlert(error: error)
                alert.messageText = "Couldn’t save the plan."
                if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
            }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: handler) } else { handler(panel.runModal()) }
    }

    /// `prod-staging.tfplan`.
    static func suggestedName(root: TofuRoot, workspace: String) -> String {
        let base = root.url.lastPathComponent
        return (workspace == TofuWorkspaces.defaultName ? base : "\(base)-\(workspace)") + ".tfplan"
    }

    /// The command to apply the saved plan, for the user to run in a shell
    /// themselves: in the root's folder, with `TF_WORKSPACE` when this
    /// window views a workspace the folder isn't on (ADR 0028). Meridian
    /// copies it and never runs it (`CommandGuard`).
    var applyCommand: String? {
        guard let savedURL else { return nil }
        return Self.applyCommand(planFile: savedURL, root: root.url,
                                 workspace: viewsWorkspace ? workspace : nil)
    }

    static func applyCommand(planFile: URL, root: URL, workspace: String?) -> String {
        let prefix = workspace.map { "TF_WORKSPACE=\(quote($0)) " } ?? ""
        return "cd \(quote(root.path)) && \(prefix)tofu apply \(quote(planFile.path))"
    }

    private static func quote(_ text: String) -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./=:,@%+"))
        if !text.isEmpty && text.unicodeScalars.allSatisfy(safe.contains) { return text }
        return "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    func copyApplyCommand() {
        guard let applyCommand else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(applyCommand, forType: .string)
    }

    /// One line for the pane and notifications: `+3 ~2 ±1 −1`, or what
    /// went wrong.
    var statusText: String {
        switch phase {
        case .configuring: "Not run"
        case .running: isStopping ? "Stopping…" : "Running"
        case .reading: "Reading the plan…"
        case .ready: plan.map { $0.summary.isEmpty && $0.drift.isEmpty ? "No changes" : $0.summary.compact } ?? ""
        case .failed: needsInit ? "Needs tofu init" : "Failed"
        case .cancelled: "Cancelled"
        }
    }
}

// MARK: - Store

extension TofuStore {
    /// Plan…: opens the options popup for `root` (the shown root by
    /// default), starting from the options last used there. While a plan
    /// runs, shows that one's output instead.
    func beginPlan(_ root: TofuRoot? = nil) {
        guard let root = root ?? selectedRoot else { return }
        if planSession?.isRunning == true {
            showPlanView()
            return
        }
        let draft = TofuPlanSession(root: root, store: self)
        if let previous = [planDraft, planSession].compactMap({ $0 }).first(where: { $0.root == root }) {
            draft.refreshOnly = previous.refreshOnly
            draft.destroy = previous.destroy
            draft.targetsText = previous.targetsText
            draft.chosenVarFiles = previous.chosenVarFiles
        }
        planDraft = draft
        isPlanPopupPresented = true
    }

    /// Plan in the popup: closes it and runs the plan it configured, its
    /// output streaming into the editor area.
    func runPlanDraft() {
        guard let draft = planDraft, draft.draft.problem == nil, planSession?.isRunning != true else { return }
        isPlanPopupPresented = false
        planSession = draft
        draft.run()
        showPlanView()
    }

    /// The last plan in the editor area, in place of a diff or resource:
    /// its output while it runs or when it failed, its changes once ready.
    func showPlanView() {
        guard planSession != nil else { return }
        showsDetail()
        closeDetail()
        showsPlan = true
    }

    /// Closes the view; a plan still running carries on, and the pane's
    /// line shows it.
    func closePlanView() {
        showsPlan = false
    }

    /// A plan ended: a ready one shows its changes in the editor area;
    /// in the background, a notification says how it went.
    func planFinished(_ session: TofuPlanSession) {
        guard session === planSession else { return }
        let name = session.root.displayName + (session.workspace == TofuWorkspaces.defaultName ? ""
                                                 : " (\(session.workspace))")
        switch session.phase {
        case .ready:
            showPlanView()
            let summary = session.plan.map { $0.summary.isEmpty ? "No changes" : $0.summary.sentence } ?? ""
            notify("Plan finished", "\(name): \(summary)")
        case .failed(let message):
            notify("Plan failed", "\(name): \(message)")
        default:
            break
        }
    }
}
