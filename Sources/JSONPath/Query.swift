import Foundation

/// A JSONPath query, as RFC 9535 defines it, limited to a subset.
///
/// The subset is the root `$`, name selectors (`.key`, `['key']` or `["key"]`), the wildcard (`.*` or `[*]`) and a
/// filter that compares 1 member of each child with a string, such as `[?@.key == 'text']`. The filter may sit in
/// parentheses. Blanks may separate segments and the parts of a bracket. Any other query is rejected, including valid
/// RFC 9535 queries outside the subset.
package struct Query: Equatable, Sendable {
    /// A step of the query.
    package enum Segment: Equatable, Sendable {
        /// The member with this name.
        case name(String)
        /// Every element of an array, or every member value of an object.
        case wildcard
        /// The children whose member `key` is a string equal to `text`.
        case filter(key: String, text: String)
    }

    package let segments: [Segment]

    package init(_ segments: [Segment]) {
        self.segments = segments
    }

    /// Reads `query`, or returns nil when it is outside the subset.
    package init?(_ query: String) {
        var parser = Parser(scalars: Array(query.unicodeScalars))
        guard let segments = parser.query() else { return nil }
        self.segments = segments
    }

    /// Returns the nodes the query selects in `root`, a value from `JSONSerialization`.
    ///
    /// The order of an object's member values is unspecified, as in RFC 9535.
    package func select(_ root: Any) -> [Any] {
        var nodes = [root]
        for segment in segments {
            nodes = nodes.flatMap { node -> [Any] in
                switch segment {
                case .name(let name):
                    (node as? [String: Any])?[name].map { [$0] } ?? []
                case .wildcard:
                    Self.children(node)
                case .filter(let key, let text):
                    Self.children(node).filter { child in
                        // RFC 9535 compares strings by Unicode scalars, without canonical equivalence.
                        ((child as? [String: Any])?[key] as? String)?.unicodeScalars.elementsEqual(text.unicodeScalars)
                            == true
                    }
                }
            }
        }
        return nodes
    }

    private static func children(_ node: Any) -> [Any] {
        (node as? [Any]) ?? (node as? [String: Any]).map { Array($0.values) } ?? []
    }
}

/// Reads the subset's grammar, which follows the ABNF of RFC 9535.
private struct Parser {
    let scalars: [Unicode.Scalar]
    var index = 0

    mutating func query() -> [Query.Segment]? {
        guard take("$") else { return nil }
        var segments: [Query.Segment] = []
        while index < scalars.count {
            skipBlanks()
            guard let segment = segment() else { return nil }
            segments.append(segment)
        }
        return segments
    }

    private mutating func segment() -> Query.Segment? {
        if take(".") {
            return take("*") ? .wildcard : shorthand().map(Query.Segment.name)
        }
        guard take("[") else { return nil }
        skipBlanks()
        let segment: Query.Segment? =
            if take("*") { .wildcard } else if take("?") { filter() } else { string().map(Query.Segment.name) }
        skipBlanks()
        return take("]") ? segment : nil
    }

    private mutating func filter() -> Query.Segment? {
        // Counted, not recursive, so a path with many parentheses can't exhaust the stack.
        var depth = 0
        skipBlanks()
        while take("(") {
            depth += 1
            skipBlanks()
        }
        guard take("@"), take("."), let key = shorthand() else { return nil }
        skipBlanks()
        guard take("="), take("=") else { return nil }
        skipBlanks()
        guard let text = string() else { return nil }
        for _ in 0..<depth {
            skipBlanks()
            guard take(")") else { return nil }
        }
        return .filter(key: key, text: text)
    }

    /// A member name without quotes: a letter, `_` or non-ASCII character, then also digits.
    private mutating func shorthand() -> String? {
        let start = index
        while index < scalars.count {
            let scalar = scalars[index]
            let canStartName =
                ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || scalar == "_"
                || scalar.value >= 0x80
            guard canStartName || (index > start && ("0"..."9").contains(scalar)) else { break }
            index += 1
        }
        return index > start ? text(from: start) : nil
    }

    /// A string in single or double quotes.
    private mutating func string() -> String? {
        guard let quote = scalars[safe: index], quote == "'" || quote == "\"" else { return nil }
        index += 1
        let start = index
        while let scalar = scalars[safe: index], scalar != quote {
            // shortcut: escapes are rejected; add RFC 9535 escapes when a list needs a quote or `\` in a name.
            guard scalar != "\\", scalar.value >= 0x20 else { return nil }
            index += 1
        }
        guard index < scalars.count else { return nil }
        let text = text(from: start)
        index += 1
        return text
    }

    private func text(from start: Int) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars[start..<index])
        return String(view)
    }

    private mutating func skipBlanks() {
        while let scalar = scalars[safe: index], [" ", "\t", "\n", "\r"].contains(scalar) {
            index += 1
        }
    }

    private mutating func take(_ scalar: Unicode.Scalar) -> Bool {
        guard scalars[safe: index] == scalar else { return false }
        index += 1
        return true
    }
}

extension Array {
    fileprivate subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
