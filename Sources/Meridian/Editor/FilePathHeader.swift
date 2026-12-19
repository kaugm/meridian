import MeridianEditor
import SwiftUI

/// The file's path within the project, just above the editor's first line:
/// lined up with the code, a little smaller and fainter than it, so it
/// reads as a note about the text rather than part of it. It is the
/// editor's `headerView`, so it scrolls with the code and is out of the
/// way once the reader scrolls down (ADR 0017). It shows nothing else: who
/// last changed the caret's line was dropped from it (ADR 0037).
struct FilePathHeader: View {
    let buffer: Buffer

    /// The code's size less this, so the note reads as secondary.
    private static let sizeReduction: CGFloat = 1.5
    /// Space above and below the row, the same on both sides.
    private static let verticalPadding: CGFloat = 6

    var body: some View {
        let codeFont = buffer.configuration.font
        let size = max(9, codeFont.pointSize - Self.sizeReduction)
        Text(buffer.path)
            .lineLimit(1)
            .truncationMode(.head)
            .help(buffer.path)
            .font(Font(codeFont.withSize(size)))
            .foregroundStyle(Color(nsColor: PaneStyle.lineNumberColor))
            .padding(.trailing, 12)
            .padding(.vertical, Self.verticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
