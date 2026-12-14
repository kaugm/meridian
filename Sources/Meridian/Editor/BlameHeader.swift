import MeridianCore
import MeridianEditor
import MeridianGit
import SwiftUI

/// The file's path within the project, then who last changed the caret's
/// line and when, VS Code's "last edited by" item: "Ada Lovelace (3 weeks
/// ago)" beside a commit glyph, with the commit's address, date, hash and
/// summary in the tooltip. It sits just above the editor's first line,
/// lined up with the code, a little smaller and fainter than the code so
/// it reads as a note about the text rather than part of it. It is the
/// editor's `headerView`, so it scrolls with the code and is out of the
/// way once the reader scrolls down (ADR 0017).
///
/// The strip keeps its height while the blame loads and for files git
/// doesn't track (they read "Not committed yet"), so the text never jumps
/// as the caret moves.
///
/// The whole file is blamed once and kept, so moving the caret costs a
/// lookup. It is blamed again, after a short pause, when the caret moves
/// in a buffer edited since (git blames the unsaved text, so line numbers
/// match and edited lines read "Not committed yet") or when the git folder
/// changes (a commit in the terminal, say).
struct BlameHeader: View {
    let buffer: Buffer
    let git: GitStore
    let context: ExecutionContext
    /// False outside a git repository and for large files, where the row
    /// shows only the path.
    let showsBlame: Bool

    /// What a blame was taken of; a different key means it is out of date.
    private struct Key: Equatable {
        let buffer: UUID
        let url: URL
        let generation: Int
        let revision: Int
    }

    /// A blame and what it was taken of. `blame` is nil when git had none
    /// (an untracked file), so that answer is kept too and not asked again.
    private struct Blamed {
        let key: Key
        let blame: GitBlame?
    }

    /// Restarts `refresh` when the caret, the file or the repository moves.
    private struct TaskID: Equatable {
        let buffer: UUID
        let url: URL
        let cursor: Buffer.Cursor
        let isDirty: Bool
        let showsBlame: Bool
        let revision: Int
    }

    @State private var blamed: Blamed?

    /// The code's size less this, so the note reads as secondary.
    private static let sizeReduction: CGFloat = 1.5
    /// Space above and below the row, the same on both sides.
    private static let verticalPadding: CGFloat = 6

    var body: some View {
        let codeFont = buffer.configuration.font
        let size = max(9, codeFont.pointSize - Self.sizeReduction)
        HStack(spacing: 5) {
            Text(buffer.path)
                .lineLimit(1)
                .truncationMode(.head)
                .layoutPriority(-1)
                .help(buffer.path)
                .padding(.trailing, 7)
            if showsBlame, let blamed, blamed.key.buffer == buffer.id {
                let commit = blamed.blame?.commit(atLine: buffer.cursor.line)
                CommitGlyph()
                    .stroke(style: StrokeStyle(lineWidth: 1.25 * size / 16, lineCap: .round))
                    .frame(width: size, height: size)
                Text(commit.map(Self.label) ?? Self.uncommitted).lineLimit(1)
                    .help(commit.map(Self.help) ?? Self.uncommittedHelp)
            }
        }
        .font(Font(codeFont.withSize(size)))
        .foregroundStyle(Color(nsColor: PaneStyle.lineNumberColor))
        .padding(.trailing, 12)
        .padding(.vertical, Self.verticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: TaskID(buffer: buffer.id, url: buffer.url, cursor: buffer.cursor,
                         isDirty: buffer.isDirty, showsBlame: showsBlame, revision: git.revision)) {
            await refresh()
        }
    }

    /// Blames the file again if the kept blame is out of date: at once for
    /// a newly selected file, after a pause for edits (so typing doesn't run
    /// git on every key; the next caret move cancels the wait).
    private func refresh() async {
        guard showsBlame else { return }
        let key = Key(buffer: buffer.id, url: buffer.url, generation: buffer.generation, revision: git.revision)
        guard blamed?.key != key else { return }
        if blamed?.key.buffer == key.buffer && blamed?.key.url == key.url {
            try? await Task.sleep(for: .milliseconds(400))
            if Task.isCancelled { return }
        }
        let contents = buffer.isDirty ? buffer.text.flatMap { try? TextFile.encode($0, format: buffer.format) } : nil
        let blame = await git.blame(buffer.url, contents: contents, context: context)
        if Task.isCancelled { return }
        blamed = Blamed(key: key, blame: blame)
    }

    private static let uncommitted = "Not committed yet"
    private static let uncommittedHelp = "This line has changes that are not committed yet."

    static func label(_ commit: GitBlame.Commit) -> String {
        if commit.isUncommitted { return uncommitted }
        return "\(commit.author) (\(commit.authorTime.formatted(.relative(presentation: .numeric))))"
    }

    static func help(_ commit: GitBlame.Commit) -> String {
        if commit.isUncommitted { return uncommittedHelp }
        let date = commit.authorTime.formatted(date: .long, time: .shortened)
        return "\(commit.author) <\(commit.authorMail)>, \(date)\n\n\(commit.summary)\n\n\(commit.shortHash)"
    }
}

/// VS Code's commit icon: a ring on a horizontal line, drawn on the 16-point
/// grid the other glyphs use (`ModeGlyph`).
private struct CommitGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 16
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        path.addEllipse(in: CGRect(x: center.x - 3.25 * s, y: center.y - 3.25 * s, width: 6.5 * s, height: 6.5 * s))
        path.move(to: CGPoint(x: rect.minX + 1 * s, y: center.y))
        path.addLine(to: CGPoint(x: center.x - 3.25 * s, y: center.y))
        path.move(to: CGPoint(x: center.x + 3.25 * s, y: center.y))
        path.addLine(to: CGPoint(x: rect.minX + 15 * s, y: center.y))
        return path
    }
}
