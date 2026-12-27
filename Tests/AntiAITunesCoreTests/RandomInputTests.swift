import Foundation
import Testing

@testable import AntiAITunesCore

/// Sends random text to the readers of downloaded lists and song titles.
///
/// A trap, such as an index out of range, ends the whole test run, so these tests also check that no text stops the app.
/// To repeat a run, set `firstSeed` to the number it printed.
struct RandomInputTests {
    /// A generator that gives the same values for the same seed.
    struct Generator: RandomNumberGenerator {
        private var state: UInt64

        init(seed: UInt64) { state = seed }

        // SplitMix64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }

        /// Returns random text, mostly from `pieces`.
        mutating func text(_ pieces: [String], upTo count: Int) -> String {
            (0..<Int.random(in: 0...count, using: &self)).map { _ in
                // Every scalar below the surrogates is valid.
                Int.random(in: 0..<8, using: &self) == 0
                    ? String(Unicode.Scalar(UInt32.random(in: 0..<0xD800, using: &self)) ?? " ")
                    : pieces.randomElement(using: &self) ?? ""
            }.joined()
        }
    }

    static let firstSeed = UInt64.random(in: 0..<1_000_000_000)
    static let seeds: Range<UInt64> = {
        // Standard error has no buffer, so a trap can't lose the line.
        FileHandle.standardError.write(Data("RandomInputTests firstSeed: \(firstSeed)\n".utf8))
        return firstSeed..<firstSeed + 5_000
    }()

    @Test func readsBackAnyQuotedCSVField() {
        let pieces = ["\"", ",", "\n", "\r", "\r\n", "a", " ", "\u{301}", "\u{FEFF}"]
        for seed in Self.seeds {
            var random = Generator(seed: seed)
            let rows = (0..<3).map { _ in (0..<2).map { _ in random.text(pieces, upTo: 6) } }
            let csv = rows.map { row in
                row.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"", options: .literal) + "\"" }
                    .joined(separator: ",")
            }.joined(separator: "\r\n")
            // Compares scalars, as String treats canonically equivalent text as equal.
            let read = CSVNames.records(csv).map { $0.map { Array($0.unicodeScalars) } }
            #expect(read == rows.map { $0.map { Array($0.unicodeScalars) } }, "seed \(seed)")
        }
    }

    @Test func readsAnyCSVWithoutBlankNames() {
        let pieces = ["\"", ",", "\n", "\r\n", "a", " ", "\u{301}"]
        for seed in Self.seeds {
            var random = Generator(seed: seed)
            // Many rows are too short to have the second column.
            let names = CSVNames.parse("a,b\n" + random.text(pieces, upTo: 30), column: "b")
            #expect(names?.contains("") == false, "seed \(seed)")
        }
    }

    @Test func readsAnyJSONPathWithoutBlankNames() throws {
        let pieces = [
            "$", ".", "*", "[", "]", "?", "@", "(", ")", "==", "'", "\"", "a", " ", "[*]", "[]", ".a", "[?@.a == 'b']",
        ]
        let json = #"{"a": [{"a": "b"}, {"a": " "}, "c", 1, null, ["d"]]}"#
        for seed in Self.seeds {
            var random = Generator(seed: seed)
            let start = ["", "$", "a[]", "$.a[*]"].randomElement(using: &random) ?? ""
            let path = start + random.text(pieces, upTo: 8)
            #expect(try JSONNames.parse(json, path: path)?.names.contains("") != true, "seed \(seed)")
        }
    }

    @Test func splitsAnyCreditWithoutBlanksOrDuplicates() {
        let pieces = [
            "(", ")", "[", "]", "{", "}", " ", "feat. ", "ft. ", "featuring ", " & ", " x ", ", ", "a", "é", "\u{301}",
        ]
        for seed in Self.seeds {
            var random = Generator(seed: seed)
            let track = Track(name: random.text(pieces, upTo: 25), artist: random.text(pieces, upTo: 15), album: "")
            let parts = track.artistParts()
            #expect(!parts.contains(""), "seed \(seed)")
            #expect(Set(parts).count == parts.count, "seed \(seed)")
        }
    }
}
