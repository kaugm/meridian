import SwiftUI

/// A title row in the side pane (ADR 0040): the view's name over the view,
/// TERMINAL over the terminal. Both are as high as the tab bar, in the
/// same font and with the same leading edge, and have no line under them.
struct PaneTitleRow<Content: View>: View {
    @ViewBuilder let content: Content
    /// The row ends where the window's inset lines do, under the tab
    /// bar's + (ADR 0042).
    @Environment(\.windowEdgeInset) private var edgeInset

    var body: some View {
        HStack(spacing: 8) { content }
            .font(PaneStyle.chromeFont(size: 11.5))
            .padding(.leading, PaneText.titleLeading)
            .padding(.trailing, edgeInset)
            .frame(maxWidth: .infinity)
            .frame(height: TabBar.height)
            .background(PaneStyle.background)
    }
}

/// The measurements the side pane's text views share, so the Git and
/// OpenTofu panes read as one plain-text page in the manner of Vim's
/// sidebars (ADR 0040).
@MainActor
enum PaneText {
    static let fontSize: CGFloat = 12
    /// A line of the page; blank lines between its parts are as high.
    static let lineHeight: CGFloat = 22
    /// Where lines start inside the view: the tree's first column.
    static let inset = FileCellView.inset
    /// Where a title row's text starts: over the lines under it.
    static let titleLeading = PaneStyle.paneInset + inset
    static let menuIconSize: CGFloat = 16
}

/// A `Label: value` line at the top of a pane: the label muted, the value
/// and whatever follows it in the pane's text colour.
struct PaneField<Value: View>: View {
    let label: String
    @ViewBuilder let value: Value

    var body: some View {
        HStack(spacing: 8) {
            Text(label + ":")
                .foregroundStyle(.secondary)
                .fixedSize()
            value
            Spacer(minLength: 0)
        }
        .font(PaneStyle.chromeFont(size: PaneText.fontSize))
        .padding(.horizontal, PaneText.inset)
        .frame(height: PaneText.lineHeight)
    }
}

/// The small caret after a value that opens a menu, as on the pane's title.
struct PaneCaret: View {
    var body: some View {
        Image(systemName: "arrowtriangle.down.fill")
            .font(.system(size: 6))
            .foregroundStyle(.secondary)
    }
}
