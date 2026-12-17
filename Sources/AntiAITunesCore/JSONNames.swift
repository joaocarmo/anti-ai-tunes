import Foundation
import JSONPath

/// Reads artist names from a JSON list.
///
/// A path is a JSONPath query (RFC 9535) in the subset that `Query` reads, such as `$.artists[*].name` or
/// `$.artists[?@.confidence == 'confirmed'].name`. The older form, which joins keys with `.` and writes `[]` for every
/// element, as in `artists[].name`, `[].name` or `names[]`, means the same as `[*]`.
enum JSONNames {
    /// Returns the segments of `path`, or nil when it is not a valid path with at least 1 `[*]` or filter.
    static func segments(_ path: String) -> [Query.Segment]? {
        let segments = path.hasPrefix("$") ? Query(path)?.segments : olderSegments(path)
        return segments.flatMap { $0.contains(where: \.visitsChildren) ? $0 : nil }
    }

    /// Returns the normalized names at `path`, without blank names, and how many entries had no name.
    ///
    /// An entry whose name is missing, not a string or blank counts as skipped. An entry that a filter leaves out does
    /// not. Returns nil when the path is not valid or when the part before its first `[*]` or filter selects no array
    /// or object. Throws when the text is not JSON.
    static func parse(_ text: String, path: String) throws -> (names: [String], skipped: Int)? {
        guard var segments = segments(path) else { return nil }
        let root = try JSONSerialization.jsonObject(
            with: Data(text.drop { $0 == "\u{FEFF}" }.utf8), options: .fragmentsAllowed)
        let head = Query(Array(segments.prefix { !$0.visitsChildren }))
        guard head.select(root).contains(where: { $0 is [Any] || $0 is [String: Any] }) else { return nil }
        // The entries are read whole, so an entry without the name still counts.
        var key: String?
        if case .name(let name) = segments.last {
            key = name
            segments.removeLast()
        }
        var names: [String] = []
        var skipped = 0
        for entry in Query(segments).select(root) {
            let value = key.map { (entry as? [String: Any])?[$0] as Any } ?? entry
            if let name = (value as? String).map(Normalizer.normalize), !name.isEmpty {
                names.append(name)
            } else {
                skipped += 1
            }
        }
        return (names, skipped)
    }

    /// The segments of a path in the older form.
    private static func olderSegments(_ path: String) -> [Query.Segment]? {
        // shortcut: keys cannot contain ".", "[" or "]"; the JSONPath form quotes such keys.
        var segments: [Query.Segment] = []
        for part in path.split(separator: ".", omittingEmptySubsequences: false) {
            var key = part
            var arrays = 0
            while key.hasSuffix("[]") {
                key = key.dropLast(2)
                arrays += 1
            }
            guard !key.contains(where: { $0 == "[" || $0 == "]" }), !key.isEmpty || arrays > 0 else { return nil }
            if !key.isEmpty { segments.append(.name(String(key))) }
            segments += Array(repeating: .wildcard, count: arrays)
        }
        return segments
    }
}

extension Query.Segment {
    /// Whether the segment selects the children of a node: a wildcard or a filter.
    var visitsChildren: Bool {
        if case .name = self { false } else { true }
    }
}
