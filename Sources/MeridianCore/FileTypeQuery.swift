/// A search field query split into file-type filters and the text to look
/// for (ADR 0023).
///
/// Infrastructure repos mix `.tf`, `.tfvars`, YAML and scripts, and the
/// question is often "show me the Terraform" rather than a name. A word
/// that starts with a dot or `*.` and is otherwise letters, digits, `_`,
/// `-` and inner dots (`.tf`, `*.tfvars`, `.tf.json`) is a type filter;
/// the remaining words, joined by single spaces, are the query. Several
/// types widen the filter (`.tf .tfvars` is either). A file passes when its
/// name ends with one of the types, ignoring case, so `.gitignore` still
/// finds the file called `.gitignore`.
///
/// Both scopes of the search field use it: Files narrows the tree to those
/// types (all of them when there is no other text), Text searches only
/// those files. In Text a query that is nothing but types is searched as
/// text instead, since filtering files with nothing to find in them would
/// show nothing.
public struct FileTypeQuery: Equatable, Sendable {
    /// The types, lowercased, each with its leading dot (`".tf"`).
    public let types: [String]
    /// The query with the type words removed.
    public let text: String

    public init(_ query: String) {
        var types: [String] = []
        var words: [Substring] = []
        for word in query.split(whereSeparator: \.isWhitespace) {
            if let type = Self.type(in: word) {
                if !types.contains(type) { types.append(type) }
            } else {
                words.append(word)
            }
        }
        self.types = types
        self.text = words.joined(separator: " ")
    }

    /// Whether the query filters by type at all.
    public var hasTypes: Bool { !types.isEmpty }

    /// Whether a file named `name` passes the type filter (always, without
    /// one).
    public func accepts(_ name: String) -> Bool {
        types.isEmpty || matchedType(in: name) != nil
    }

    /// The character offsets of the type that `name` ends with, for
    /// highlighting a type-only match; empty when none does.
    public func typePositions(in name: String) -> [Int] {
        guard let type = matchedType(in: name) else { return [] }
        let count = name.count
        return Array((count - type.count)..<count)
    }

    /// The longest type `name` ends with, so `.tf.json` wins over `.json`.
    private func matchedType(in name: String) -> String? {
        let lower = name.lowercased()
        return types.filter { lower.hasSuffix($0) }.max { $0.count < $1.count }
    }

    /// `.tf` or `*.tf` → `".tf"`; nil for any other word.
    private static func type(in word: Substring) -> String? {
        var rest = word
        if rest.hasPrefix("*") { rest = rest.dropFirst() }
        guard rest.hasPrefix("."), rest.count > 1 else { return nil }
        let body = rest.dropFirst()
        guard body.first != ".", body.last != ".",
              body.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == "." })
        else { return nil }
        return rest.lowercased()
    }
}
