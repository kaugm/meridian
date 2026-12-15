import SwiftUI

/// Icons that SF Symbols doesn't have, drawn as shapes so they take the
/// foreground style (selected, dimmed) like the symbols beside them in the
/// sidebar's mode row.
///
/// They are drawn on a 16-point grid and scale to the frame they get.
enum ModeGlyph {
    /// Source control as VS Code draws it: a stem with a dot at each end and
    /// a branch curving in from a third dot on the right.
    case git
    /// OpenTofu's mark: a block of tofu seen corner-on, an isometric cube
    /// with a shaded top.
    case tofu
    /// The side pane's show/hide button, copied from the "SidebarRight"
    /// glyph of Claude Code's icon font: a rounded, nearly square window
    /// outline with a short vertical bar floating inside it near the right
    /// edge. The bar stops short of the outline, unlike the full divider
    /// (and list lines) of `sidebar.right`.
    case panelRight
    /// A menu button's icon, `align-left`: two left-aligned lines, the
    /// lower one shorter. Used for the Files root row's menu.
    case alignLeft

    /// The glyph sized to sit beside SF Symbols in a `Label`.
    var view: some View { icon(size: 16) }

    /// The glyph in a `size`-point square, its strokes scaled with it so it
    /// keeps the weight of the SF Symbols beside it.
    func icon(size: CGFloat) -> some View {
        let lineWidth = 1.25 * size / 16
        return Group {
            switch self {
            case .git:
                GitGlyphShape()
                    .stroke(style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            case .tofu:
                ZStack {
                    TofuTopFace().fill().opacity(0.35)
                    TofuGlyphShape()
                        .stroke(style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                }
            case .panelRight:
                PanelRightGlyphShape()
                    .stroke(style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            case .alignLeft:
                AlignLeftGlyphShape()
                    .stroke(style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: Shapes

/// The outline of `ModeGlyph.git`.
private struct GitGlyphShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 16
        func p(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: rect.minX + x * s, y: rect.minY + y * s)
        }
        let r = 1.75 * s
        var path = Path()
        for center in [p(4.5, 3), p(4.5, 13), p(11.5, 5)] {
            path.addEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
        }
        // The stem between the two left dots.
        path.move(to: p(4.5, 4.75))
        path.addLine(to: p(4.5, 11.25))
        // The branch from the right dot, curving down into the stem.
        path.move(to: p(11.5, 6.75))
        path.addCurve(to: p(4.5, 11.25), control1: p(11.5, 9.5), control2: p(6.5, 9))
        return path
    }
}

/// The outline of `ModeGlyph.panelRight`: a 14 by 12 rounded rectangle
/// centred on the 16-point grid, and a bar 3.6 points long three-quarters
/// of the way across, centred vertically: the proportions of Claude Code's
/// glyph, measured from its icon font, at the size its title bar shows it
/// (about 16 by 14 points with the stroke).
private struct PanelRightGlyphShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 16
        func p(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: rect.minX + x * s, y: rect.minY + y * s)
        }
        var path = Path()
        path.addRoundedRect(in: CGRect(origin: p(1, 2), size: CGSize(width: 14 * s, height: 12 * s)),
                            cornerSize: CGSize(width: 2.6 * s, height: 2.6 * s), style: .continuous)
        path.move(to: p(11.5, 6.2))
        path.addLine(to: p(11.5, 9.8))
        return path
    }
}

/// The lines of `ModeGlyph.alignLeft`: a 12-point line over an 8-point
/// one, both starting 2 points in, set 4 points apart about the middle of
/// the 16-point grid.
private struct AlignLeftGlyphShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 16
        func p(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: rect.minX + x * s, y: rect.minY + y * s)
        }
        var path = Path()
        path.move(to: p(2, 6))
        path.addLine(to: p(14, 6))
        path.move(to: p(2, 10))
        path.addLine(to: p(10, 10))
        return path
    }
}

/// The corners of `ModeGlyph.tofu`'s cube, on the 16-point grid.
private enum TofuCorners {
    static let top = (8.0, 1.5)
    static let upperRight = (14.0, 4.75)
    static let lowerRight = (14.0, 11.25)
    static let bottom = (8.0, 14.5)
    static let lowerLeft = (2.0, 11.25)
    static let upperLeft = (2.0, 4.75)
    static let center = (8.0, 8.0)

    static func point(_ corner: (Double, Double), in rect: CGRect) -> CGPoint {
        let s = min(rect.width, rect.height) / 16
        return CGPoint(x: rect.minX + corner.0 * s, y: rect.minY + corner.1 * s)
    }
}

/// The cube's edges: its outline and the three edges meeting at the near
/// corner.
private struct TofuGlyphShape: Shape {
    func path(in rect: CGRect) -> Path {
        let c = TofuCorners.self
        func p(_ corner: (Double, Double)) -> CGPoint { c.point(corner, in: rect) }
        var path = Path()
        path.addLines([p(c.top), p(c.upperRight), p(c.lowerRight), p(c.bottom),
                       p(c.lowerLeft), p(c.upperLeft)])
        path.closeSubpath()
        path.move(to: p(c.upperLeft))
        path.addLine(to: p(c.center))
        path.addLine(to: p(c.upperRight))
        path.move(to: p(c.center))
        path.addLine(to: p(c.bottom))
        return path
    }
}

/// The cube's top face, shaded so it reads as a solid block.
private struct TofuTopFace: Shape {
    func path(in rect: CGRect) -> Path {
        let c = TofuCorners.self
        func p(_ corner: (Double, Double)) -> CGPoint { c.point(corner, in: rect) }
        var path = Path()
        path.addLines([p(c.top), p(c.upperRight), p(c.center), p(c.upperLeft)])
        path.closeSubpath()
        return path
    }
}
