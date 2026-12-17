import Foundation
import Testing

@testable import JSONPath

struct QueryTests {
    /// Runs the JSONPath Compliance Test Suite, a copy in `cts/`.
    ///
    /// The subset must reject every invalid query and give the expected nodes for every query it accepts. It may
    /// reject valid queries outside the subset, so the accepted count is pinned: a parser that rejects too much fails.
    /// The count goes up when the subset grows.
    @Test func agreesWithTheComplianceTestSuite() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "cts/cts.json")
        let suite = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let tests = try #require(suite?["tests"] as? [[String: Any]])
        var accepted = 0
        for test in tests {
            let name = test["name"] as? String ?? ""
            let query = Query(try #require(test["selector"] as? String))
            if test["invalid_selector"] as? Bool == true {
                #expect(query == nil, "\(name)")
                continue
            }
            guard let query else { continue }
            accepted += 1
            let found = try Self.json(query.select(try #require(test["document"])))
            let expected = try (test["result"].map { [$0] } ?? test["results"] as? [Any] ?? []).map(Self.json)
            #expect(expected.contains(found), "\(name)")
        }
        #expect(accepted == 59)
    }

    @Test func readsTheSubset() {
        #expect(Query("$")?.segments == [])
        #expect(Query("$.artists[*].name")?.segments == [.name("artists"), .wildcard, .name("name")])
        #expect(Query(#"$['artist name'][ "x" ].*"#)?.segments == [.name("artist name"), .name("x"), .wildcard])
        #expect(Query("$ .a\t[*]")?.segments == [.name("a"), .wildcard])
        #expect(Query("$.é_1")?.segments == [.name("é_1")])
        let filter = Query.Segment.filter(key: "confidence", text: "confirmed")
        for query in [
            "$[?@.confidence == 'confirmed']", #"$[?@.confidence=="confirmed"]"#,
            "$[ ? ( (@.confidence == 'confirmed') ) ]",
        ] {
            #expect(Query(query)?.segments == [filter], "\(query)")
        }
        #expect(Query("$[?@.a == 'x.y]']")?.segments == [.filter(key: "a", text: "x.y]")])
    }

    @Test func rejectsQueriesOutsideTheSubset() {
        for query in [
            "", "a", " $", "$ ", "$.", "$..a", "$.1a", "$[]", "$[0]", "$['a','b']", "$['a'", "$['a", "$['a\\'b']",
            "$['a\u{1}']", "$[?]", "$[?@]", "$[?@.a]", "$[?@.a != 'x']", "$[?@.a == 1]", "$[?@.a == 'x'",
            "$[?(@.a == 'x']", "$[?$.a == 'x']", "$[?@['a'] == 'x']", "$[?@. == 'x']", "$[?@.a = 'x']",
        ] {
            #expect(Query(query) == nil, "\(query)")
        }
    }

    @Test func selectsNodes() throws {
        let document = try JSONSerialization.jsonObject(
            with: Data(
                #"""
                {"artists": [
                    {"name": "Atomship", "confidence": "confirmed"},
                    {"name": "Smokey September", "confidence": "heuristic"},
                    {"name": "Example One"},
                    {"name": "Example Two", "confidence": 1},
                    "confirmed",
                    {"name": null, "confidence": "confirmed"}
                ], "count": {"a": 1}}
                """#.utf8))
        let names = Query("$.artists[?@.confidence == 'confirmed'].name")?.select(document)
        #expect(try names.map(Self.json) == Self.json(["Atomship", NSNull()] as [Any]))
        #expect(Query("$.artists[*].name")?.select(document).count == 5)
        #expect(try Query("$.count.*").map { try Self.json($0.select(document)) } == Self.json([1]))
        #expect(Query("$.missing[*]")?.select(document).isEmpty == true)
        #expect(Query("$.artists.name")?.select(document).isEmpty == true)
        #expect(Query("$.artists[0]") == nil)
    }

    @Test func comparesStringsByUnicodeScalars() throws {
        let document = try JSONSerialization.jsonObject(with: Data(#"[{"a": "é"}]"#.utf8))
        #expect(Query("$[?@.a == 'é']")?.select(document).isEmpty == true)
        #expect(Query("$[?@.a == 'e\u{301}']")?.select(document).count == 1)
    }

    @Test func buildsAQueryFromSegments() {
        #expect(Query([.name("a"), .wildcard]) == Query("$.a[*]"))
    }

    /// The JSON text of `value`, with sorted keys, to compare nodes.
    private static func json(_ value: Any) throws -> String {
        String(
            decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed]),
            as: UTF8.self)
    }
}
