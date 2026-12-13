import Foundation

/// Reads artist names from a JSON list.
///
/// A path joins keys with `.`. `[]` after a key, or alone, steps into every element of an array, as in
/// `artists[].name`, `[].name` or `names[]`.
enum JSONNames {
    enum Step: Equatable {
        case key(String)
        case each
    }

    /// Returns the steps in `path`, or nil when it is not a valid path with at least 1 `[]`.
    static func steps(_ path: String) -> [Step]? {
        // shortcut: keys cannot contain ".", "[" or "]"; add quoting when a list needs such a key.
        var steps: [Step] = []
        for part in path.split(separator: ".", omittingEmptySubsequences: false) {
            var key = part
            var arrays = 0
            while key.hasSuffix("[]") {
                key = key.dropLast(2)
                arrays += 1
            }
            guard !key.contains(where: { $0 == "[" || $0 == "]" }), !key.isEmpty || arrays > 0 else { return nil }
            if !key.isEmpty { steps.append(.key(String(key))) }
            steps += Array(repeating: .each, count: arrays)
        }
        return steps.contains(.each) ? steps : nil
    }

    /// Returns the normalized names at `path`, without blank names, and how many entries had no name.
    ///
    /// Inside an array, an entry without the key, or whose name is not a string or is blank, counts as skipped.
    /// Returns nil when the path is not valid or does not lead into an array. Throws when the text is not JSON.
    static func parse(_ text: String, path: String) throws -> (names: [String], skipped: Int)? {
        guard let steps = steps(path) else { return nil }
        let root = try JSONSerialization.jsonObject(
            with: Data(text.drop { $0 == "\u{FEFF}" }.utf8), options: .fragmentsAllowed)
        var values: [Any] = [root]
        var skipped = 0
        var isInsideArray = false
        for step in steps {
            var next: [Any] = []
            for value in values {
                switch step {
                case .key(let key):
                    if let found = (value as? [String: Any])?[key] {
                        next.append(found)
                        continue
                    }
                case .each:
                    if let found = value as? [Any] {
                        next += found
                        continue
                    }
                }
                guard isInsideArray else { return nil }
                skipped += 1
            }
            isInsideArray = isInsideArray || step == .each
            values = next
        }
        var names: [String] = []
        for value in values {
            if let name = (value as? String).map(Normalizer.normalize), !name.isEmpty {
                names.append(name)
            } else {
                skipped += 1
            }
        }
        return (names, skipped)
    }
}
