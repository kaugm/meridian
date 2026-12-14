import Foundation

/// Which expanded folders the file tree pins to its top while it scrolls,
/// so a deep scroll still shows where the visible rows live (as VS Code's
/// sticky scroll does).
///
/// A folder sticks while its row has scrolled out above its slot and some
/// of its contents are still in view. Slots stack downwards, one per
/// level: the outermost folder first. When the deepest pinned folder's
/// contents run out, its header is pushed up by the row after them rather
/// than vanishing, so the hand-over to the next folder is continuous.
/// Pure geometry over the flat rows, so it is tested here; the table in the
/// app target only draws the result.
public enum StickyFolders {
    /// The pinned rows and how far the deepest one is pushed up.
    public struct Layout: Equatable, Sendable {
        /// Indices into the rows, outermost first; one per slot.
        public var rows: [Int]
        /// Zero or negative: how far the last header sits above its slot.
        public var offset: Double

        public init(rows: [Int], offset: Double) {
            self.rows = rows
            self.offset = offset
        }

        public static let none = Layout(rows: [], offset: 0)

        /// The headers' total height.
        public func height(rowHeight: Double) -> Double {
            rows.isEmpty ? 0 : Double(rows.count) * rowHeight + offset
        }
    }

    /// The headers for the rows scrolled to `top` (the first visible
    /// point, in row coordinates), at most `maxCount` of them. Every row is
    /// `rowHeight` tall, as in the tree.
    public static func layout(rows: [FileRow], top: Double, rowHeight: Double, maxCount: Int) -> Layout {
        guard rowHeight > 0, maxCount > 0, top > 0, !rows.isEmpty else { return .none }
        var pinned: [Int] = []
        while pinned.count < maxCount {
            // The row just under the headers so far: it decides the next one.
            let slot = top + Double(pinned.count) * rowHeight
            let index = Int(slot / rowHeight)
            guard index < rows.count else { break }
            var chain = ancestors(of: index, in: rows)
            // The row itself sticks once it has scrolled up under its slot.
            if hasVisibleChildren(index, in: rows) && Double(index) * rowHeight < slot {
                chain.append(index)
            }
            guard chain.count > pinned.count, Array(chain.prefix(pinned.count)) == pinned else { break }
            pinned.append(chain[pinned.count])
        }
        guard let last = pinned.last else { return .none }
        let contentsEnd = Double(subtreeEnd(of: last, in: rows)) * rowHeight
        let offset = min(0, contentsEnd - (top + Double(pinned.count) * rowHeight))
        return Layout(rows: pinned, offset: offset)
    }

    // MARK: Tree structure

    /// The folders containing the row, outermost first: each the nearest
    /// earlier row that is less deep. Works on filtered rows too, where a
    /// level may be skipped.
    static func ancestors(of index: Int, in rows: [FileRow]) -> [Int] {
        var result: [Int] = []
        var depth = rows[index].depth
        var candidate = index - 1
        while depth > 0 && candidate >= 0 {
            if rows[candidate].depth < depth {
                result.append(candidate)
                depth = rows[candidate].depth
            }
            candidate -= 1
        }
        return result.reversed()
    }

    /// True when rows nested in this one follow it.
    static func hasVisibleChildren(_ index: Int, in rows: [FileRow]) -> Bool {
        index + 1 < rows.count && rows[index + 1].depth > rows[index].depth
    }

    /// The index just past the row's nested rows.
    static func subtreeEnd(of index: Int, in rows: [FileRow]) -> Int {
        var end = index + 1
        while end < rows.count && rows[end].depth > rows[index].depth { end += 1 }
        return end
    }
}
