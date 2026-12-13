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
        #expect(list?.skipped == 2)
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
        #expect(try JSONNames.parse(#"{"artists": {"name": "Atomship"}}"#, path: "artists[].name") == nil)
        #expect(try JSONNames.parse(#"["Atomship"]"#, path: "artists[]") == nil)
        #expect(try JSONNames.parse("[]", path: "artists") == nil)
    }

    @Test func checksThePath() {
        #expect(JSONNames.steps("artists[].name") == [.key("artists"), .each, .key("name")])
        #expect(JSONNames.steps("[]") == [.each])
        #expect(JSONNames.steps("a[][].b") == [.key("a"), .each, .each, .key("b")])
        #expect(JSONNames.steps("artist name[]") == [.key("artist name"), .each])
        for path in ["", "artists", "artists.name", ".[]", "a..b[]", "a[0]", "a[]]", "a[].", "[[]"] {
            #expect(JSONNames.steps(path) == nil, "\(path)")
        }
    }
}
