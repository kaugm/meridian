/// Fuzzy name matching for the search field's Files scope, which filters the file tree.
///
/// The query's characters must appear in the name in order, ignoring case
/// (`vlyml` matches `values.yaml`). Matches score higher when they start
/// the name, follow a separator or a case change, or run together, so
/// `main` ranks `main.tf` above `domain_name.tf`. Matched positions are
/// returned for highlighting.
public enum FuzzyMatch {
    /// A successful match.
    public struct Result: Equatable, Sendable {
        /// Higher is better.
        public let score: Int
        /// Offsets of the matched characters in the name, in `Character`s.
        public let positions: [Int]
    }

    /// Matches `query` against `name`; nil when it doesn't match. An empty
    /// query matches everything with score 0.
    public static func match(_ query: String, in name: String) -> Result? {
        let needle = Array(query.lowercased())
        if needle.isEmpty { return Result(score: 0, positions: []) }
        let original = Array(name)
        let haystack = original.map { Character($0.lowercased()) }
        guard needle.count <= haystack.count else { return nil }

        // Greedy left-to-right match, then a pass from the end that pulls
        // each matched character as far right as it can go while staying in
        // order, then a forward pass preferring word starts. Cheap, and good
        // enough for file names (no full alignment needed).
        var positions: [Int] = []
        positions.reserveCapacity(needle.count)
        var index = 0
        for char in needle {
            while index < haystack.count && haystack[index] != char { index += 1 }
            guard index < haystack.count else { return nil }
            positions.append(index)
            index += 1
        }
        positions = preferWordStarts(positions, needle: needle, haystack: haystack, original: original)
        return Result(score: score(positions, original: original), positions: positions)
    }

    /// Moves each matched character to a later word start when one exists
    /// before the next match, so the highlight lands on the start of a word
    /// rather than on a letter in the middle of an earlier one (`ya` in
    /// `my-yaml`).
    private static func preferWordStarts(_ positions: [Int], needle: [Character], haystack: [Character], original: [Character]) -> [Int] {
        var result = positions
        for k in stride(from: result.count - 1, through: 0, by: -1) {
            let limit = k + 1 < result.count ? result[k + 1] : haystack.count
            if isWordStart(result[k], original) { continue }
            var candidate = limit - 1
            while candidate > result[k] {
                if haystack[candidate] == needle[k] && isWordStart(candidate, original) {
                    result[k] = candidate
                    break
                }
                candidate -= 1
            }
        }
        return result
    }

    private static func isWordStart(_ index: Int, _ chars: [Character]) -> Bool {
        if index == 0 { return true }
        let previous = chars[index - 1]
        if "._-/ ".contains(previous) { return true }
        return previous.isLowercase && chars[index].isUppercase
    }

    private static func score(_ positions: [Int], original: [Character]) -> Int {
        var score = 0
        for (k, position) in positions.enumerated() {
            score += 1
            if isWordStart(position, original) { score += 8 }
            if k > 0 && positions[k - 1] == position - 1 { score += 5 }
        }
        if positions.first == 0 { score += 10 }
        // Prefer shorter names and earlier matches among equals.
        score -= original.count / 4
        score -= (positions.first ?? 0) / 2
        return score
    }
}
