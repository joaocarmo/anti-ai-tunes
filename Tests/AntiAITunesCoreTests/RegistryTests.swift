import Foundation
import Testing

@testable import AntiAITunesCore

@MainActor
struct RegistryTests {
    let log = EventLog()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let cennoxx = "https://raw.githubusercontent.com/CennoxX/spotify-ai-blocker/main/SpotifyAiArtists.csv"

    /// A registry entry for `https://example.com/<id>.txt`, named "List <ID>".
    static func entry(
        _ id: String, on: Bool = false, url: String? = nil, format: String = "lines", field: String? = nil,
        tier: String = "curated", includes: [String] = []
    ) -> [String: Any] {
        var entry: [String: Any] = [
            "id": id, "name": "List \(id.uppercased())", "url": url ?? "https://example.com/\(id).txt",
            "format": format, "license": "MIT", "attribution": "Example", "homepage": "https://example.com",
            "tier": tier, "includes": includes, "isEnabledByDefault": on,
        ]
        entry["field"] = field
        return entry
    }

    func file(_ lists: [Any], version: Int = 1, name: String = "Example Registry") -> Data {
        // swift-format-ignore: NeverUseForceTry
        try! JSONSerialization.data(withJSONObject: ["version": version, "name": name, "lists": lists])
    }

    func ok(_ body: Data, etag: String? = nil) -> Result<HTTPResponse, any Error> {
        .success(HTTPResponse(status: 200, etag: etag, body: body))
    }

    func names(_ names: String...) -> Result<HTTPResponse, any Error> {
        ok(Data(names.joined(separator: "\n").utf8))
    }

    func refresher(_ answers: [String: [Result<HTTPResponse, any Error>]], store: Store? = nil) -> (
        SourceRefresher, FakeHTTP
    ) {
        let http = FakeHTTP(log: log, responses: [])
        http.answers = answers
        let refresher = SourceRefresher(
            store: store ?? temporaryStore(directory), http: http, clock: FakeClock(log: log))
        return (refresher, http)
    }

    func problem(_ data: Data) -> String? {
        do {
            _ = try RegistryFile.parse(data)
            return nil
        } catch {
            return error.message
        }
    }

    /// The file at `path` in this repository.
    static func repositoryFile(_ path: String) throws -> Data {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        return try Data(contentsOf: root.appendingPathComponent(path))
    }

    @Test func matchesTheRegistrySchemaInThisRepository() throws {
        let schema = try #require(
            try JSONSerialization.jsonObject(with: Self.repositoryFile("lists/registry.schema.json")) as? [String: Any])
        let version = (schema["properties"] as? [String: Any])?["version"] as? [String: Any]
        #expect(version?["const"] as? Int == RegistryFile.version)
        let list = try #require((schema["$defs"] as? [String: Any])?["list"] as? [String: Any])
        let properties = try #require(list["properties"] as? [String: Any])
        let required = try #require(list["required"] as? [String])
        func values(_ key: String) -> [String]? { (properties[key] as? [String: Any])?["enum"] as? [String] }
        #expect(values("format") == SourceFormat.allCases.map(\.rawValue))
        #expect(values("tier") == ListTier.allCases.map(\.rawValue))
        // The app reads every key the schema describes, and needs exactly the keys the schema requires. A CSV list
        // also needs its field, as the schema's condition says.
        let entry = Self.entry("a", format: "csv", field: "artist")
        #expect(Set(entry.keys) == Set(properties.keys))
        for key in entry.keys {
            var trimmed = entry
            trimmed[key] = nil
            let isRead = (try? RegistryFile.parse(file([trimmed, Self.entry("b")])))?.lists.count == 2
            #expect(isRead == !(required.contains(key) || key == "field"), "\(key)")
        }
    }

    @Test func parsesTheRegistryFileInThisRepository() throws {
        let data = try Self.repositoryFile("lists/registry.json")
        let parsed = try RegistryFile.parse(data)
        let raw = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        // A skipped entry would remove that list, and the users' switches for it, from every install.
        #expect(parsed.lists.count == (raw["lists"] as? [Any])?.count)
        #expect(parsed.name == "Anti-AI Tunes")
        #expect(parsed.lists.map(\.id) == ["cennoxx", "loved-music", "ammit", "mankidev"])
        #expect(parsed.lists.filter(\.isOn).map(\.id) == ["cennoxx"])
        let ids = Set(parsed.lists.map(\.id))
        #expect(parsed.lists.allSatisfy { Set($0.includes).isSubset(of: ids) })
        // A new database holds the same default list, so the first download changes nothing.
        let seeded = Store(directory: directory).registries()
        #expect(seeded.map(\.url.absoluteString) == [defaultRegistryURL])
        #expect(seeded.first?.name == parsed.name)
        #expect(seeded.first?.lists == parsed.lists.filter { $0.id == "cennoxx" })
    }

    @Test func skipsInvalidEntriesAndDuplicates() throws {
        var unknownFormat = Self.entry("format")
        unknownFormat["format"] = "xml"
        var blankName = Self.entry("name")
        blankName["name"] = " "
        var badHomepage = Self.entry("homepage")
        badHomepage["homepage"] = "example.com"
        var withoutIncludes = Self.entry("json", format: "json", field: " artists[].name ")
        withoutIncludes["includes"] = nil
        let parsed = try RegistryFile.parse(
            file([
                Self.entry("lines", field: "ignored"), unknownFormat, blankName, badHomepage, "not an entry",
                Self.entry("tier", tier: "guess"), Self.entry("http", url: "http://example.com/http.txt"),
                Self.entry(" "), Self.entry("csv-none", format: "csv"),
                Self.entry("csv-blank", format: "csv", field: " "),
                Self.entry("json-bad", format: "json", field: "artists"),
                Self.entry("lines", url: "https://example.com/other.txt"),
                Self.entry("same-address", url: "https://EXAMPLE.com/lines.txt"), withoutIncludes,
                Self.entry("csv", format: "csv", field: "artist", tier: "heuristic"),
            ])
        )
        let lists = parsed.lists
        #expect(lists.map(\.id) == ["lines", "json", "csv"])
        #expect(
            parsed.unreadable == ["format", "name", "homepage", "tier", "http", "csv-none", "csv-blank", "json-bad"])
        #expect(lists.map(\.field) == [nil, "artists[].name", "artist"])
        #expect(lists.map(\.includes) == [[], [], []])
        #expect(lists.map(\.tier) == [.curated, .curated, .heuristic])
    }

    @Test func rejectsAFileItCannotUse() throws {
        #expect(problem(Data("<html>".utf8)) == "The file isn't a valid registry.")
        #expect(problem(file([Self.entry("a")], version: 2)) == "This registry needs a newer version of Anti-AI Tunes.")
        #expect(problem(Data(#"{"version": 1, "name": "Example"}"#.utf8)) == "The file isn't a valid registry.")
        #expect(try RegistryFile.parse(file([Self.entry("a")], name: " ")).name == nil)
        let unnamed = try JSONSerialization.data(withJSONObject: ["version": 1, "lists": [Self.entry("a")]])
        #expect(try RegistryFile.parse(unnamed).name == nil)
        #expect(problem(file([Self.entry("a", url: "http://example.com/a.txt")])) == "The registry has no valid lists.")
        #expect(problem(file([Self.entry("a")])) == nil)
    }

    @Test func startsWithTheDefaultRegistryAndList() {
        let (lists, _) = refresher([:])
        #expect(lists.sources.map(\.url.absoluteString) == [cennoxx])
        #expect(lists.sources.map(\.isAddedByUser) == [false])
        #expect(
            lists.sections == [
                ListSection(
                    id: 1, title: nil,
                    registry: ListRow(
                        id: .registry(1), title: "Anti-AI Tunes",
                        details: [["raw.githubusercontent.com", "1 list"], ["Not checked yet"]], error: nil),
                    lists: [
                        ListRow(
                            id: .entry(registry: 1, list: "cennoxx"), title: "CennoxX",
                            details: [["raw.githubusercontent.com", "0 artists"], ["MIT", "CennoxX"]], error: nil,
                            isOn: true,
                            homepage: URL(string: "https://github.com/CennoxX/spotify-ai-blocker"))
                    ])
            ])
        #expect(lists.form(for: .source(1)) == nil)
        #expect(lists.removal(for: .source(1)).canChange == false)
        #expect(lists.removal(for: .entry(registry: 1, list: "cennoxx")).canChange == false)
        #expect(lists.removal(for: nil) == Removal(title: "Remove", message: "", canChange: false))
        #expect(lists.registryForm(for: .source(1)) == nil)
    }

    @Test func followsTheRegistryUntilTheUserSwitches() async {
        let first = file([Self.entry("a", on: true), Self.entry("b"), Self.entry("c")])
        let second = file([Self.entry("a"), Self.entry("b"), Self.entry("c", on: true)])
        let (lists, _) = refresher([
            defaultRegistryURL: [ok(first, etag: "1"), ok(second, etag: "2")],
            "https://example.com/a.txt": [names("Atomship")],
            "https://example.com/b.txt": [names("Smokey September"), names("Smokey September")],
            "https://example.com/c.txt": [names("The Velvet Sundown")],
        ])
        await lists.refreshAll()
        #expect(lists.names == ["atomship"])
        await lists.setOn(.entry(registry: 1, list: "b"), isOn: true)
        #expect(lists.names == ["atomship", "smokey september"])
        await lists.refreshAll()
        // A follows its new default, B keeps the user's switch, and C starts at its default.
        #expect(lists.names == ["smokey september", "the velvet sundown"])
        #expect(lists.registries[0].lists.map(\.isEnabledByUser) == [nil, true, nil])
        let (relaunched, _) = refresher([:])
        #expect(relaunched.registries == lists.registries)
        #expect(relaunched.sources.map(\.url) == lists.sources.map(\.url))
    }

    @Test func usesAllListsOnce() async {
        let (lists, _) = refresher([
            defaultRegistryURL: [ok(file([Self.entry("a", on: true), Self.entry("b")]))],
            "https://example.com/a.txt": [names("Atomship")],
            "https://example.com/b.txt": [names("Smokey September")],
        ])
        await lists.refreshAll()
        await lists.useAllLists()
        #expect(lists.names == ["atomship", "smokey september"])
        let downloads = log.events.count
        await lists.useAllLists()
        #expect(log.events.count == downloads)
        #expect(lists.registries[0].lists.map(\.isEnabledByUser) == [true, true])
        #expect(refresher([:]).0.registries[0].lists.map(\.isEnabledByUser) == [true, true])
    }

    @Test func turningAListOffDropsItsNames() async {
        let (lists, _) = refresher([
            defaultRegistryURL: [ok(file([Self.entry("a", on: true)]))],
            "https://example.com/a.txt": [names("Atomship")],
        ])
        await lists.refreshAll()
        var changes = 0
        lists.onChange = { changes += 1 }
        await lists.setOn(.entry(registry: 1, list: "a"), isOn: false)
        #expect(lists.names.isEmpty)
        #expect(lists.sources.isEmpty)
        #expect(changes == 1)
        await lists.setOn(.entry(registry: 1, list: "missing"), isOn: true)
        await lists.setOn(.entry(registry: 9, list: "a"), isOn: true)
        await lists.setOn(.source(1), isOn: true)
        await lists.remove(.entry(registry: 1, list: "a"))
        #expect(lists.sources.isEmpty)
        #expect(lists.registries[0].lists.map(\.isEnabledByUser) == [false])
    }

    @Test func keepsOneListPerAddressAndTheUsersOwnLists() async throws {
        let other = "https://example.org/registry.json"
        let mine = "https://example.com/mine.txt"
        let (lists, _) = refresher([
            defaultRegistryURL: [ok(file([Self.entry("a", on: true), Self.entry("b", on: true, url: mine)]))],
            other: [
                ok(
                    file([
                        Self.entry("same", on: true, url: "https://example.com/a.txt", format: "csv", field: "artist")
                    ]))
            ],
            mine: [names("Smokey September"), names("Smokey September")],
            "https://example.com/a.txt": [names("Atomship"), ok(Data("artist\nAtomship".utf8))],
        ])
        var form = SourceForm()
        form.url = mine
        form.format = .lines
        await lists.save(form)
        await lists.refreshAll()
        var registry = RegistryForm()
        registry.url = other
        await lists.save(registry)
        #expect(lists.sources.map(\.url.absoluteString) == [mine, "https://example.com/a.txt"])
        #expect(lists.sources.map(\.format) == [.lines, .lines])
        let mineID = try #require(lists.sources.first?.id)
        #expect(lists.removal(for: .source(mineID)).title == "Remove this list?")
        #expect(lists.sections.map(\.title) == [nil, nil, "Your Lists"])
        await lists.setOn(.entry(registry: 1, list: "b"), isOn: false)
        #expect(lists.sources.count == 2)
        // The other registry now names the shared list first, so its format counts.
        await lists.remove(.registry(1))
        #expect(lists.sources.map(\.format) == [.lines, .csv])
        #expect(lists.names == ["atomship", "smokey september"])
        await lists.remove(.registry(2))
        #expect(lists.sources.map(\.url.absoluteString) == [mine])
        #expect(lists.sections.map(\.title) == ["Your Lists"])
    }

    @Test func keepsTheStoredListsWhenTheRegistryFails() async {
        let registry = file([Self.entry("a", on: true)])
        let (lists, _) = refresher([
            defaultRegistryURL: [
                ok(registry, etag: "r"), .success(HTTPResponse(status: 500, etag: nil, body: Data())),
                .failure(HTTPBody.TooLargeError()), .failure(CancellationError()),
                ok(file([Self.entry("a")], version: 2)), .success(HTTPResponse(status: 304, etag: "r", body: Data())),
            ],
            "https://example.com/a.txt": Array(repeating: names("Atomship"), count: 6),
        ])
        await lists.refreshAll()
        let stored = lists.registries
        var errors: [String?] = []
        for _ in 1...5 {
            await lists.refreshAll()
            errors.append(lists.sections[0].rows[0].error)
            if errors.count == 1 { #expect(lists.hasErrors) }
        }
        #expect(errors[0] == "The server answered 500.")
        #expect(errors[1] == "The registry is larger than 1 MB.")
        #expect(errors[2]?.hasPrefix("Couldn't download the registry: ") == true)
        #expect(errors[3] == "This registry needs a newer version of Anti-AI Tunes.")
        #expect(errors[4] == nil)
        #expect(!lists.hasErrors)
        #expect(lists.names == ["atomship"])
        #expect(lists.registries[0].lists == stored[0].lists)
        #expect(log.events.filter { $0.hasSuffix("max=1000000") }.dropFirst().allSatisfy { $0.contains("etag=r") })
    }

    @Test func runsOfflineOnTheFirstLaunch() async {
        let (lists, _) = refresher([
            defaultRegistryURL: [.failure(CancellationError())], cennoxx: [.failure(CancellationError())],
        ])
        await lists.refreshAll()
        #expect(lists.hasErrors)
        #expect(lists.sources.map(\.url.absoluteString) == [cennoxx])
        let rows = lists.sections[0].rows
        #expect(rows[0].error?.hasPrefix("Couldn't download the registry: ") == true)
        #expect(rows[1].error?.hasPrefix("Couldn't download the list: ") == true)
    }

    @Test func saysWhenAListIncludesAnotherListThatIsOn() async {
        let (lists, _) = refresher([
            defaultRegistryURL: [
                ok(
                    file([
                        Self.entry("a", on: true, includes: ["b", "missing"]),
                        Self.entry("b", on: true, tier: "heuristic"),
                    ]))
            ],
            "https://example.com/a.txt": [names("Atomship", "Smokey September")],
            "https://example.com/b.txt": [names("Smokey September")],
        ])
        await lists.refreshAll()
        #expect(lists.sections[0].rows[1].note == "Already includes List B, which is also on.")
        #expect(lists.sections[0].rows[2].details == [["example.com", "1 artist", "Rule-based"], ["MIT", "Example"]])
        await lists.setOn(.entry(registry: 1, list: "b"), isOn: false)
        #expect(lists.sections[0].rows[1].note == nil)
        #expect(lists.sections[0].rows[2].details == [["example.com", "Rule-based"], ["MIT", "Example"]])
    }

    @Test func treatsARegistryChangeToAListAsAnEdit() async {
        let csv = "https://example.com/a.csv"
        let before = file([
            Self.entry("a", on: true, url: csv, format: "csv", field: "artist"), Self.entry("b", on: true),
        ])
        let after = file([
            Self.entry("a", on: true, url: csv, format: "csv", field: "name"),
            Self.entry("b", on: true, url: "https://example.com/b2.txt"),
        ])
        let (lists, _) = refresher([
            defaultRegistryURL: [ok(before), ok(after)],
            csv: [ok(Data("artist\nAtomship".utf8)), ok(Data("name\nSmokey September".utf8))],
            "https://example.com/b.txt": [names("The Velvet Sundown")],
            "https://example.com/b2.txt": [names("Test Artist One")],
        ])
        await lists.refreshAll()
        #expect(lists.names == ["atomship", "the velvet sundown"])
        var changes = 0
        lists.onChange = { changes += 1 }
        await lists.refreshAll()
        #expect(lists.names == ["smokey september", "test artist one"])
        #expect(lists.sources.map(\.field) == ["name", nil])
        #expect(changes == 4)
    }

    @Test func resetsARegistryThatTheUserAddsAgain() async {
        let registry = file([Self.entry("a", on: true), Self.entry("b")])
        let (lists, _) = refresher([
            defaultRegistryURL: [ok(registry), ok(registry)],
            "https://example.com/a.txt": [names("Atomship"), names("Atomship")],
            "https://example.com/b.txt": [names("Smokey September")],
        ])
        await lists.refreshAll()
        await lists.setOn(.entry(registry: 1, list: "a"), isOn: false)
        await lists.setOn(.entry(registry: 1, list: "b"), isOn: true)
        #expect(lists.removal(for: .registry(1)).title == "Remove this registry?")
        await lists.remove(.registry(1))
        #expect(lists.sections.isEmpty)
        #expect(lists.sources.isEmpty)
        var form = RegistryForm()
        #expect(form.title == "Add Registry")
        form.url = defaultRegistryURL
        await lists.save(form)
        #expect(lists.registries.first?.lists.map(\.isEnabledByUser) == [nil, nil])
        #expect(lists.names == ["atomship"])
    }

    @Test func checksAndEditsARegistryAddress() async throws {
        let (lists, http) = refresher([:])
        var form = RegistryForm()
        #expect(lists.problem(form) == "Enter an address that starts with https://.")
        form.url = "HTTPS://RAW.githubusercontent.com/joaocarmo/anti-ai-tunes/main/lists/registry.json"
        #expect(lists.problem(form) == "This registry is already added.")
        await lists.save(form)
        #expect(lists.registries.count == 1)
        var edit = try #require(lists.registryForm(for: .registry(1)))
        #expect(edit.title == "Edit Registry")
        #expect(lists.problem(edit) == nil)
        edit.url = "https://example.com/missing.json"
        http.answers[edit.url] = [.success(HTTPResponse(status: 404, etag: nil, body: Data()))]
        await lists.save(edit)
        // The registry keeps its lists until the new address downloads.
        #expect(lists.sections[0].rows[0].details == [["example.com", "1 list"], ["Not checked yet"]])
        #expect(lists.sections[0].rows[0].error == "The server answered 404.")
        #expect(lists.registries[0].lists.map(\.id) == ["cennoxx"])
        #expect(lists.sources.map(\.url.absoluteString) == [cennoxx])
        #expect(refresher([:]).0.registries[0].lists.map(\.id) == ["cennoxx"])
        // Saving without changes downloads the registry again.
        http.answers[edit.url] = [ok(file([Self.entry("a")], name: "Example"))]
        await lists.save(edit)
        #expect(lists.sections[0].rows[0].error == nil)
        #expect(lists.sections[0].rows[0].title == "Example")
        #expect(lists.sections[0].rows[0].details.first == ["example.com", "1 list"])
        #expect(lists.sections[0].rows[0].details.last?.first?.hasPrefix("Checked ") == true)
        #expect(lists.sources.isEmpty)
    }

    @Test func changesNothingWhenTheDatabaseCannotOpen() async throws {
        try Data().write(to: directory)
        let (lists, _) = refresher([:])
        #expect(lists.registries.isEmpty)
        var form = RegistryForm()
        form.url = "https://example.com/registry.json"
        #expect(lists.problem(form) == "Changes can't be saved, because the database didn't open.")
        await lists.save(form)
        #expect(lists.registries.isEmpty)
    }

    @Test func dropsARegistryDownloadThatTheUserChangedMeanwhile() async {
        let other = "https://example.org/registry.json"
        let (lists, http) = refresher([
            defaultRegistryURL: [ok(file([Self.entry("a")])), ok(file([Self.entry("a")]))],
            other: [ok(file([Self.entry("b")]))],
            cennoxx: [ok(Data("artist\nAtomship".utf8))],
        ])
        var form = RegistryForm()
        form.url = other
        await lists.save(form)
        // The download of the first registry removes the second one, which then never downloads.
        http.onGet = { await lists.remove(.registry(2)) }
        await lists.refreshAll()
        #expect(lists.registries.map(\.id) == [1])
        // The download of the only registry removes it.
        http.onGet = { await lists.remove(.registry(1)) }
        await lists.refreshAll()
        #expect(lists.registries.isEmpty)
        #expect(!lists.hasErrors)
    }

    @Test func downloadsOnlyHTTPSRegistries() async throws {
        let store = temporaryStore(directory)
        // Only a hand-edited database holds these addresses.
        try await store.queue?.write {
            try $0.execute(sql: "UPDATE registry SET url = 'file:///registry.json', name = NULL")
            try $0.execute(sql: "UPDATE registryList SET url = 'file:///ai.txt'")
        }
        let (lists, _) = refresher([:], store: store)
        await lists.refreshAll()
        let rows = lists.sections[0].rows
        #expect(rows[0].title == "")
        #expect(rows[0].details == [["1 list"], ["Not checked yet"]])
        #expect(rows[0].error == "The address must start with https://.")
        #expect(rows[1].details == [["0 artists"], ["MIT", "CennoxX"]])
        #expect(rows[1].error == "The address must start with https://.")
    }

    @Test func keepsAListThatTheRegistryWritesInAWayThisVersionCannotRead() async {
        var newer = Self.entry("a", on: true)
        newer["format"] = "yaml"
        let (lists, _) = refresher([
            defaultRegistryURL: [
                ok(file([Self.entry("a"), Self.entry("b")]), etag: "q"), ok(file([newer, Self.entry("b")]), etag: "r"),
            ],
            "https://example.com/a.txt": [names("Atomship"), names("Atomship")],
        ])
        await lists.refreshAll()
        #expect(lists.registries[0].etag == "q")
        await lists.setOn(.entry(registry: 1, list: "a"), isOn: true)
        await lists.refreshAll()
        // No ETag, so a newer version of the app downloads the whole registry and reads the entry.
        #expect(lists.registries[0].etag == nil)
        #expect(refresher([:]).0.registries[0].etag == nil)
        #expect(lists.registries[0].lists.map(\.id) == ["b", "a"])
        #expect(lists.registries[0].lists.last?.format == .lines)
        #expect(lists.registries[0].lists.last?.isEnabledByUser == true)
        #expect(lists.names == ["atomship"])
        #expect(!lists.hasErrors)
    }

    @Test func tellsHowToAcceptASmallerRegistryList() async {
        let (lists, _) = refresher([
            defaultRegistryURL: [ok(file([Self.entry("a", on: true)]))],
            "https://example.com/a.txt": [
                names("Atomship", "Smokey September", "The Velvet Sundown"), names("Atomship"), names("Atomship"),
            ],
        ])
        await lists.refreshAll()
        await lists.refreshAll()
        #expect(
            lists.sections[0].rows[1].error
                == "The list lost more than half its names, so the app kept the old ones. "
                + "To use the smaller list, turn it off and on again.")
        await lists.setOn(.entry(registry: 1, list: "a"), isOn: false)
        await lists.setOn(.entry(registry: 1, list: "a"), isOn: true)
        #expect(lists.names == ["atomship"])
        #expect(!lists.hasErrors)
    }

    @Test func acceptsASmallerListThatAnotherRegistryAlsoTurnsOn() async {
        let other = "https://example.com/registry.json"
        let (lists, _) = refresher([
            defaultRegistryURL: [ok(file([Self.entry("a", on: true)]))],
            other: [ok(file([Self.entry("a", on: true)])), ok(file([Self.entry("a", on: true)]))],
            "https://example.com/a.txt": [
                names("Atomship", "Smokey September", "The Velvet Sundown"), names("Atomship"), names("Atomship"),
            ],
        ])
        var form = RegistryForm()
        form.url = other
        await lists.save(form)
        await lists.refreshAll()
        #expect(lists.hasErrors)
        // Registry 2 still turns the address on, so the list stays, and turning it on accepts the smaller list.
        await lists.setOn(.entry(registry: 1, list: "a"), isOn: false)
        #expect(lists.sources.count == 1)
        await lists.setOn(.entry(registry: 1, list: "a"), isOn: true)
        #expect(lists.names == ["atomship"])
        #expect(!lists.hasErrors)
    }

    @Test func downloadsAgainAListTheUserRemovesWhenARegistryReadsItAnotherWay() async throws {
        let mine = "https://example.com/a.csv"
        let (lists, _) = refresher([
            defaultRegistryURL: [ok(file([Self.entry("a", on: true, url: mine, format: "csv", field: "artist")]))],
            mine: [names("Atomship"), names("Atomship"), names("name,artist", "x,Smokey September")],
        ])
        var form = SourceForm()
        form.url = mine
        form.format = .lines
        await lists.save(form)
        await lists.refreshAll()
        let id = try #require(lists.sources.first?.id)
        #expect(
            lists.removal(for: .source(id)).message == "The app stops skipping the artists that only this list names.")
        await lists.remove(.source(id))
        #expect(lists.sources.map(\.isAddedByUser) == [false])
        #expect(lists.sources.map(\.format) == [.csv])
        #expect(lists.sources.first?.id != id)
        #expect(lists.names == ["smokey september"])
    }

    @Test func handsTheUsersListToARegistryThatTurnsItsAddressOn() async throws {
        let mine = "https://example.com/a.txt"
        let (lists, _) = refresher([
            defaultRegistryURL: [ok(file([Self.entry("a", on: true)]))],
            mine: Array(repeating: names("Atomship"), count: 5),
            "https://example.com/other.txt": [names("Smokey September")],
        ])
        var form = SourceForm()
        form.url = mine
        form.format = .lines
        await lists.save(form)
        await lists.refreshAll()
        let id = try #require(lists.sources.first?.id)
        #expect(
            lists.removal(for: .source(id)).message
                == "A registry's list that is on has the same address, so the list moves to that registry.")
        // Removing the user's list keeps its names, under the registry.
        await lists.remove(.source(id))
        #expect(lists.sources.map(\.isAddedByUser) == [false])
        #expect(lists.names == ["atomship"])
        #expect(refresher([:]).0.sources.map(\.isAddedByUser) == [false])
        // Editing the user's list away from the address gives the address to the registry.
        await lists.setOn(.entry(registry: 1, list: "a"), isOn: false)
        await lists.save(form)
        var edit = try #require(lists.form(for: .source(lists.sources[0].id)))
        await lists.setOn(.entry(registry: 1, list: "a"), isOn: true)
        #expect(lists.sources.count == 1)
        edit.url = "https://example.com/other.txt"
        await lists.save(edit)
        #expect(lists.sources.map(\.url.absoluteString) == ["https://example.com/other.txt", mine])
        #expect(lists.names == ["atomship", "smokey september"])
    }
}
