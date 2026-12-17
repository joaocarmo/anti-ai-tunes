import Testing

@testable import AntiAITunesCore

struct JSONNamesTests {
    @Test func readsNamesAtAPath() throws {
        let list = try #require(
            try JSONNames.parse(
                #"{"artists": [{"name": "The Velvet Sundown"}, {"name": "Atomship", "score": 7}]}"#,
                path: "artists[].name"))
        #expect(list.names == ["the velvet sundown", "atomship"])
        #expect(list.skipped == 0)
    }

    @Test func readsTopLevelArraysNestedArraysAndArraysOfNames() throws {
        #expect(try JSONNames.parse(#"[{"name": "Atomship"}]"#, path: "[].name")?.names == ["atomship"])
        #expect(try JSONNames.parse("\u{FEFF}[\"Atomship\"]", path: "[]")?.names == ["atomship"])
        #expect(try JSONNames.parse(#"{"names": ["Atomship", "Smokey September"]}"#, path: "names[]")?.skipped == 0)
        let nested = #"{"groups": [{"artists": ["Atomship"]}, {"artists": ["Smokey September"]}, {}, {"artists": 1}]}"#
        let list = try JSONNames.parse(nested, path: "groups[].artists[]")
        #expect(list?.names == ["atomship", "smokey september"])
        // Only the entries at the last array count: the groups without artists select none.
        #expect(list?.skipped == 0)
        #expect(try JSONNames.parse("[[\"Atomship\"], [\"Example One\"]]", path: "[][]")?.names.count == 2)
    }

    @Test func countsEntriesWithoutAName() throws {
        let list = try JSONNames.parse(
            #"[{"name": "Atomship"}, {"name": null}, {"name": 3}, {"name": " "}, {}, "Example One", {"name": true}]"#,
            path: "[].name")
        #expect(list?.names == ["atomship"])
        #expect(list?.skipped == 6)
    }

    @Test func findsNothingOutsideTheShapeThePathDescribes() throws {
        #expect(throws: (any Error).self) { try JSONNames.parse("not json", path: "[]") }
        #expect(try JSONNames.parse("not json", path: "artists") == nil)
        #expect(try JSONNames.parse(#"{"names": []}"#, path: "artists[].name") == nil)
        #expect(try JSONNames.parse(#"["Atomship"]"#, path: "artists[]") == nil)
        #expect(try JSONNames.parse("[]", path: "artists") == nil)
    }

    @Test func readsJSONPathQueries() throws {
        let text = #"""
            {"artists": [
                {"name": "Atomship", "confidence": "confirmed"},
                {"name": "Smokey September", "confidence": "heuristic"},
                {"confidence": "confirmed"},
                {"name": "Example One"}
            ]}
            """#
        let all = try JSONNames.parse(text, path: "$.artists[*].name")
        #expect(all?.names == ["atomship", "smokey september", "example one"])
        #expect(all?.skipped == 1)
        let confirmed = try JSONNames.parse(text, path: "$.artists[?@.confidence == 'confirmed'].name")
        #expect(confirmed?.names == ["atomship"])
        #expect(confirmed?.skipped == 1)
        #expect(try JSONNames.parse(text, path: "$.artists[*]")?.skipped == 4)
        #expect(try JSONNames.parse(text, path: "$.missing[*].name") == nil)
    }

    @Test func readsTheValuesOfAnObject() throws {
        let list = try JSONNames.parse(#"{"artists": {"a": {"name": "Atomship"}, "b": "x"}}"#, path: "artists[].name")
        #expect(list?.names == ["atomship"])
        #expect(list?.skipped == 1)
    }

    @Test func checksThePath() {
        #expect(JSONNames.segments("artists[].name") == [.name("artists"), .wildcard, .name("name")])
        #expect(JSONNames.segments("[]") == [.wildcard])
        #expect(JSONNames.segments("a[][].b") == [.name("a"), .wildcard, .wildcard, .name("b")])
        #expect(JSONNames.segments("artist name[]") == [.name("artist name"), .wildcard])
        #expect(JSONNames.segments("$.artists[*].name") == [.name("artists"), .wildcard, .name("name")])
        #expect(JSONNames.segments("$[?@.a == 'b']") == [.filter(key: "a", text: "b")])
        for path in [
            "", "artists", "artists.name", ".[]", "a..b[]", "a[0]", "a[]]", "a[].", "[[]", "$", "$.artists", "$[]",
        ] {
            #expect(JSONNames.segments(path) == nil, "\(path)")
        }
    }
}
