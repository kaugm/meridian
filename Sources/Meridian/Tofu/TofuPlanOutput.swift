import MeridianCore
import MeridianTofu
import SwiftUI

/// `tofu plan`'s output in the editor area (ADR 0046), under the plan
/// view's header: a bar that says where the plan is or how it ended, in
/// the place of a finished plan's summary bar, then the lines as they
/// arrive, in tofu's colours.
struct TofuPlanOutput: View {
    let session: TofuPlanSession
    let tofu: TofuStore

    var body: some View {
        VStack(spacing: 0) {
            statusBar
            Hairline(color: PaneStyle.divider).editorInset()
            TofuPlanOutputLines(session: session)
        }
    }

    private var hasFailed: Bool {
        if case .failed = session.phase { true } else { false }
    }

    private var statusBar: some View {
        HStack(spacing: 14) {
            status
            if !session.request.description.isEmpty {
                Text(session.request.description)
                    .foregroundStyle(session.request.destroy ? Color(nsColor: Ayu.error.color) : .secondary)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 8)
            if session.needsInit {
                Button("Run tofu init…") { tofu.confirmInit(session.root) }
                    .buttonStyle(.borderless)
            }
        }
        .font(PaneStyle.chromeFont(size: 12))
        .labelStyle(.titleAndIcon)
        .lineLimit(1)
        .editorInset()
        .frame(height: 30)
        .background(hasFailed ? Color(nsColor: Ayu.error.color).opacity(0.07) : .clear)
    }

    @ViewBuilder private var status: some View {
        switch session.phase {
        case .configuring:
            EmptyView()
        case .running(let since):
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini)
                TimelineView(.periodic(from: since, by: 1)) { context in
                    Text("\(session.isStopping ? "Stopping" : "Running") tofu plan · "
                         + "\(Int(context.date.timeIntervalSince(since)))s")
                        .monospacedDigit()
                }
            }
            .foregroundStyle(.secondary)
        case .reading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini)
                Text("Reading the plan…")
            }
            .foregroundStyle(.secondary)
        case .ready:
            Label(session.statusText, systemImage: "checkmark.circle").foregroundStyle(.secondary)
        case .failed(let message):
            Label(message, systemImage: "xmark.circle.fill")
                .foregroundStyle(Color(nsColor: Ayu.error.color))
                .help(message)
        case .cancelled:
            Label("Cancelled", systemImage: "stop.circle").foregroundStyle(.secondary)
        }
    }
}

/// The output, scrolled to its end as lines arrive. Long lines wrap, as in
/// a terminal.
private struct TofuPlanOutputLines: View {
    let session: TofuPlanSession

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(session.lines) { line in
                        Text(Self.attributed(line))
                            .font(.system(size: 12, design: .monospaced))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.id)
                    }
                }
                .textSelection(.enabled)
                .padding(.vertical, 12)
                .editorInset()
            }
            // Opened on a plan that already wrote output: at its end too.
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .onChange(of: session.lines.last?.id) { _, last in
                if let last { proxy.scrollTo(last, anchor: .bottom) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    static func attributed(_ line: TofuPlanSession.Line) -> AttributedString {
        guard !line.runs.isEmpty else { return AttributedString(" ") }
        var text = AttributedString()
        for run in line.runs {
            var part = AttributedString(run.text)
            if let index = run.style.foreground {
                part.foregroundColor = TofuPlanStyle.color(ansi: index)
            } else if line.isError {
                part.foregroundColor = Color(nsColor: Ayu.error.color)
            }
            if run.style.bold { part.inlinePresentationIntent = .stronglyEmphasized }
            if run.style.dim { part.foregroundColor = .secondary }
            if run.style.underline { part.underlineStyle = .single }
            text += part
        }
        return text
    }
}
