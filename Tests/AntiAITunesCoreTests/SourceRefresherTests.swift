import Foundation
import Testing

@testable import AntiAITunesCore

@MainActor
struct SourceRefresherTests {
    let log = EventLog()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let csv = Data("artist,id\nAtomship,1\nSmokey September,2\n".utf8)
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    let defaultURL = "https://raw.githubusercontent.com/CennoxX/spotify-ai-blocker/main/SpotifyAiArtists.csv"

    /// A refresher whose store has no registry, and whose default list counts as added by the user.
    ///
    /// Tests of registries use `RegistryTests`.
    func refresher(
        _ responses: [Result<HTTPResponse, any Error>], clock: FakeClock? = nil, store: Store? = nil
    ) -> (SourceRefresher, FakeHTTP) {
        let store = store ?? temporaryStore(directory)
        try? store.queue?.write { try $0.execute(sql: "DELETE FROM registry; UPDATE source SET isAddedByUser = 1") }
        let http = FakeHTTP(log: log, responses: responses)
        let refresher = SourceRefresher(store: store, http: http, clock: clock ?? FakeClock(log: log))
        return (refresher, http)
    }

    func ok(_ body: Data, etag: String? = nil) -> Result<HTTPResponse, any Error> {
        .success(HTTPResponse(status: 200, etag: etag, body: body))
    }

    func form(_ url: String, _ format: SourceFormat = .lines, column: String = "artist") -> SourceForm {
        var form = SourceForm()
        form.url = url
        form.format = format
        form.csvColumn = column
        return form
    }

    @Test func startsWithTheDefaultList() {
        let (lists, _) = refresher([])
        #expect(lists.sources.map(\.url.absoluteString) == [defaultURL])
        #expect(lists.sources.first?.field == "artist")
        #expect(lists.names.isEmpty)
        #expect(
            lists.rows == [
                ListRow(
                    id: .source(1), title: "SpotifyAiArtists.csv",
                    details: [["raw.githubusercontent.com", "0 artists"], ["Not checked yet"]],
                    error: nil)
            ])
    }

    @Test func downloadsParsesAndCachesTheList() async {
        let (first, _) = refresher([ok(csv, etag: "\"v1\"")])
        await first.refreshAll()
        #expect(first.names == ["atomship", "smokey september"])
        let source = first.sources[0]
        #expect(source.etag == "\"v1\"")
        #expect(source.changedAt == date)
        #expect(source.checkedAt == date)
        #expect(log.events == ["get etag=none max=32000000"])

        let (second, _) = refresher([.success(HTTPResponse(status: 304, etag: "\"v1\"", body: Data()))])
        #expect(second.sources == first.sources)
        await second.refreshAll()
        #expect(log.events.last == "get etag=\"v1\" max=32000000")
        #expect(second.names == ["atomship", "smokey september"])
    }

    @Test func onlyDifferentNamesUpdateTheChangeDate() async {
        let clock = FakeClock(log: log)
        let changed = clock.now
        let (lists, _) = refresher(
            [
                ok(csv, etag: "e"), .success(HTTPResponse(status: 304, etag: "e", body: Data())), ok(csv, etag: "f"),
            ], clock: clock)
        var changes = 0
        lists.onChange = { changes += 1 }
        await lists.refreshAll()
        for _ in 1...2 {
            clock.now = clock.now.addingTimeInterval(60)
            await lists.refreshAll()
            #expect(lists.sources[0].checkedAt == clock.now)
            #expect(lists.sources[0].changedAt == changed)
        }
        #expect(changes == 1)
        #expect(refresher([]).0.sources[0].checkedAt == clock.now)
    }

    @Test func keepsTheNamesAndSaysWhyOnAnyFailure() async throws {
        let (lists, _) = refresher([
            ok(csv),
            .failure(HTTPBody.TooLargeError()),
            .failure(CancellationError()),
            .success(HTTPResponse(status: 500, etag: nil, body: Data())),
            .success(HTTPResponse(status: nil, etag: nil, body: Data())),
            ok(Data("name\nX".utf8)),
            ok(Data("artist\n \n".utf8)),
            ok(Data("<!DOCTYPE html>\n<html>".utf8)),
            ok(csv),
        ])
        await lists.refreshAll()
        let cached = lists.sources
        var errors: [String] = []
        for _ in 1...7 {
            await lists.refreshAll()
            errors.append(try #require(lists.rows[0].error))
        }
        #expect(lists.sources == cached)
        #expect(lists.hasErrors)
        #expect(errors[0] == "The list is larger than 32 MB.")
        #expect(errors[1].hasPrefix("Couldn't download the list: "))
        #expect(
            Array(errors[2...]) == [
                "The server answered 500.", "The server did not answer over HTTP.",
                "The list has no \"artist\" column.", "The list is empty.",
                "The address returned a web page, not a list.",
            ])
        await lists.refreshAll()
        #expect(lists.rows[0].error == nil)
        #expect(!lists.hasErrors)
    }

    @Test func rejectsAListThatLostMoreThanHalfItsNames() async throws {
        func csv(_ names: String...) -> Data { Data((["artist"] + names).joined(separator: "\n").utf8) }
        let (lists, _) = refresher([
            ok(csv("Atomship", "Smokey September", "The Velvet Sundown", "Example One", "Example Two"), etag: "a"),
            ok(csv("Atomship"), etag: "b"),
            ok(csv("Atomship", "Smokey September", "The Velvet Sundown"), etag: "c"),
            ok(csv("Atomship"), etag: "d"),
            ok(csv("Atomship"), etag: "d"),
        ])
        var changes = 0
        lists.onChange = { changes += 1 }
        await lists.refreshAll()
        await lists.refreshAll()
        #expect(lists.sources[0].etag == "a")
        #expect(
            lists.rows[0].error
                == "The list lost more than half its names, so the app kept the old ones. "
                + "To use the smaller list, choose Edit… and click Save.")
        await lists.refreshAll()
        #expect(lists.names == ["atomship", "smokey september", "the velvet sundown"])
        #expect(changes == 2)
        await lists.refreshAll()
        #expect(lists.hasErrors)
        await lists.save(try #require(lists.form(for: 1)))
        #expect(lists.names == ["atomship"])
        #expect(lists.sources[0].etag == "d")
        #expect(!lists.hasErrors)
    }

    @Test func refreshesEvery24Hours() async {
        let clock = FakeClock(log: log)
        clock.sleepsLeft = 1
        let response = HTTPResponse(status: 304, etag: nil, body: Data())
        await refresher([.success(response), .success(response)], clock: clock).0.run()
        let get = "get etag=none max=32000000"
        #expect(log.events == [get, "sleep 86400", get, "sleep 86400"])
    }

    @Test func doesNotStartASecondRefreshOfAllLists() async {
        let (lists, http) = refresher([ok(csv)])
        http.onGet = {
            #expect(lists.isRefreshing)
            await lists.refreshAll()
        }
        await lists.refreshAll()
        #expect(log.events.count == 1)
        #expect(!lists.isRefreshing)
    }

    @Test func addsAListOf1NamePerLine() async throws {
        let (lists, _) = refresher([ok(Data("Atomship\r\n\n# Sundown\n  smokey   september \n".utf8))])
        var changes = 0
        lists.onChange = { changes += 1 }
        await lists.save(form("https://example.com/ai.txt"))
        #expect(lists.names == ["atomship", "# sundown", "smokey september"])
        #expect(changes == 1)
        let added = try #require(lists.sources.last)
        #expect(added.format == .lines)
        #expect(added.field == nil)
        #expect(refresher([]).0.sources == lists.sources)
        #expect(lists.rows.last?.title == "ai.txt")
        #expect(lists.form(for: added.id)?.csvColumn == "artist")
        #expect(lists.rows.last?.details.first == ["example.com", "3 artists"])
        let dates = try #require(lists.rows.last?.details.last)
        #expect(dates.map { $0.prefix { $0 != " " } } == ["Changed", "Checked"])
    }

    @Test func editsAListAndDropsItsOldNames() async throws {
        let (lists, _) = refresher([ok(csv), ok(Data("name\nThe Velvet Sundown\n".utf8))])
        await lists.refreshAll()
        var edit = try #require(lists.form(for: 1))
        #expect([edit.url, edit.format.rawValue, edit.csvColumn] == [defaultURL, "csv", "artist"])
        #expect(edit.title == "Edit List")
        edit.csvColumn = " name "
        var changes = 0
        lists.onChange = { changes += 1 }
        await lists.save(edit)
        #expect(lists.names == ["the velvet sundown"])
        #expect(lists.sources[0].field == "name")
        #expect(changes == 2)
        #expect(log.events == ["get etag=none max=32000000", "get etag=none max=32000000"])
    }

    @Test func removesAList() async {
        let (lists, _) = refresher([])
        var changes = 0
        lists.onChange = { changes += 1 }
        #expect(
            lists.removal(for: .source(1))
                == Removal(
                    title: "Remove this list?",
                    message: "The app stops skipping the artists that only this list names.", canChange: true))
        await lists.remove(.source(1))
        #expect(lists.sources.isEmpty)
        #expect(changes == 1)
        #expect(refresher([]).0.sources.isEmpty)
    }

    @Test func removesNothingWithoutASelection() async {
        let (lists, _) = refresher([])
        var changes = 0
        lists.onChange = { changes += 1 }
        await lists.remove(nil)
        #expect(lists.sources.count == 1)
        #expect(changes == 0)
    }

    @Test func keepsTheDefaultListInMemoryWithoutADatabase() async throws {
        try Data().write(to: directory)
        let (lists, _) = refresher([ok(csv)])
        #expect(lists.sources.map(\.url.absoluteString) == [defaultURL])
        await lists.refreshAll()
        #expect(lists.names == ["atomship", "smokey september"])
        let add = form("https://example.com/ai.txt")
        #expect(lists.problem(add) == "Changes can't be saved, because the database didn't open.")
        await lists.save(add)
        #expect(lists.sources.count == 1)
    }

    @Test func savingAnUnchangedListOnlyDownloadsItAgain() async throws {
        let (lists, _) = refresher([ok(csv, etag: "e"), .failure(CancellationError())])
        await lists.refreshAll()
        await lists.save(try #require(lists.form(for: 1)))
        #expect(log.events.last == "get etag=e max=32000000")
        #expect(lists.rows[0].error?.hasPrefix("Couldn't download the list: ") == true)
        #expect(lists.sources[0].etag == "e")
        #expect(lists.names == ["atomship", "smokey september"])
        #expect(refresher([]).0.names == ["atomship", "smokey september"])
    }

    @Test func readsATextListWithAByteOrderMarkAndRejectsAWebPage() async {
        let (lists, _) = refresher([
            ok(Data("\u{FEFF}Atomship\nSmokey September\n".utf8)), ok(Data("\n  <!DOCTYPE html>\n<html>".utf8)),
            ok(Data("<HTML>\n".utf8)), ok(Data("<3 Beats\nAtomship\n".utf8)),
        ])
        lists.remove(id: 1)
        await lists.save(form("https://example.com/ai.txt"))
        #expect(lists.names == ["atomship", "smokey september"])
        await lists.refreshAll()
        #expect(lists.rows[0].error == "The address returned a web page, not a list.")
        #expect(lists.names == ["atomship", "smokey september"])
        await lists.refreshAll()
        #expect(lists.rows[0].error == "The address returned a web page, not a list.")
        await lists.refreshAll()
        #expect(lists.names == ["<3 beats", "atomship"])
    }

    @Test func downloadsOnlyHTTPSAddresses() async throws {
        let store = temporaryStore(directory)
        _ = store.addSource(url: try #require(URL(string: "file:///ai.txt")), format: .lines, field: nil)
        let (lists, _) = refresher([], store: store)
        lists.remove(id: 1)
        await lists.refreshAll()
        #expect(log.events.isEmpty)
        #expect(lists.rows[0].error == "The address must start with https://.")
    }

    @Test func dropsADownloadForAListRemovedMeanwhile() async {
        let store = temporaryStore(directory)
        let (lists, http) = refresher([ok(csv)], store: store)
        http.onGet = { lists.remove(id: 1) }
        await lists.refreshAll()
        #expect(lists.sources.isEmpty)
        #expect(!lists.hasErrors)
        #expect(store.failure == nil)
    }

    @Test func skipsAListRemovedDuringARefreshOfAllLists() async {
        let (lists, http) = refresher([ok(csv)])
        await lists.save(form("https://example.com/ai.txt"))
        http.responses = [ok(csv)]
        log.events = []
        http.onGet = { lists.remove(id: 2) }
        await lists.refreshAll()
        #expect(log.events.count == 1)
    }

    @Test func sendsTheCurrentETagOfAListEditedAndRevertedMeanwhile() async throws {
        let (lists, http) = refresher([ok(Data("Atomship\n".utf8), etag: "a")])
        await lists.save(form("https://example.com/ai.txt"))
        let original = try #require(lists.form(for: 2))
        var edited = original
        edited.url = "https://example.com/other.txt"
        http.responses = [
            .failure(CancellationError()), .failure(CancellationError()),
            .success(HTTPResponse(status: 304, etag: "a", body: Data())), ok(Data("Atomship\n".utf8)),
        ]
        log.events = []
        http.onGet = {
            await lists.save(edited)
            await lists.save(original)
        }
        await lists.refreshAll()
        #expect(log.events.count == 4)
        #expect(log.events.last == "get etag=none max=32000000")
        #expect(lists.names == ["atomship"])
    }

    @Test func dropsADownloadForAListEditedMeanwhile() async throws {
        let (lists, http) = refresher([ok(Data("Atomship\n".utf8)), ok(csv)])
        let edit = form("https://example.com/ai.txt")
        var edited = try #require(lists.form(for: 1))
        edited.url = edit.url
        edited.format = edit.format
        http.onGet = { await lists.save(edited) }
        await lists.refreshAll()
        #expect(lists.names == ["atomship"])
        #expect(lists.sources.map(\.url.absoluteString) == ["https://example.com/ai.txt"])
    }

    @Test func explainsWhatTheFormNeeds() {
        let (lists, _) = refresher([])
        let new = SourceForm()
        #expect(new.title == "Add List")
        #expect(new.needsField)
        #expect(lists.problem(new) == "Enter an address that starts with https://.")
        #expect(lists.problem(form("http://example.com/ai.txt")) == "Enter an address that starts with https://.")
        #expect(lists.problem(form("https:///ai.txt")) == "Enter an address that starts with https://.")
        #expect(
            lists.problem(form(" https://example.com/ai.csv ", .csv, column: " "))
                == "Enter the column that holds the artist names.")
        #expect(lists.problem(form(defaultURL, .csv)) == "This list is already added.")
        let capitals = "HTTPS://Raw.GitHubusercontent.com/CennoxX/spotify-ai-blocker/main/SpotifyAiArtists.csv"
        #expect(lists.problem(form(capitals, .csv)) == "This list is already added.")
        var edit = SourceForm(lists.sources[0])
        edit.format = .lines
        #expect(!edit.needsField)
        #expect(lists.problem(edit) == nil)
        #expect(lists.form(for: nil as ListRowID?) == nil)
    }

    @Test func savesNothingTheFormDoesNotAllow() async {
        let (lists, _) = refresher([])
        await lists.save(SourceForm())
        #expect(lists.sources.count == 1)
        #expect(log.events.isEmpty)
    }

    @Test func savesNothingWhenTheStoreRefuses() async throws {
        let store = temporaryStore(directory)
        let (lists, _) = refresher([])
        let url = try #require(URL(string: "https://example.com/ai.txt"))
        let other = try #require(store.addSource(url: url, format: .lines, field: nil))
        await lists.save(form("https://example.com/ai.txt"))
        var edit = try #require(lists.form(for: 1))
        edit.url = url.absoluteString
        await lists.save(edit)
        #expect(lists.sources.map(\.id) == [1])
        #expect(store.sources().map(\.id) == [1, other])
        #expect(log.events.isEmpty)
    }

    @Test func showsListsWithUnusualAddresses() throws {
        // Only a hand-edited database holds the last 2.
        let store = temporaryStore(directory)
        for address in ["https://example.com", "file:///ai.txt", "https://example.com/no-column.csv"] {
            _ = store.addSource(url: try #require(URL(string: address)), format: .lines, field: nil)
        }
        let rows = refresher([]).0.rows
        #expect(rows[1].title == "example.com")
        #expect(rows[2].title == "ai.txt")
        #expect(rows[2].details == [["0 artists"], ["Not checked yet"]])
    }

    @Test func saysWhenACSVListHasNoColumn() async throws {
        let store = temporaryStore(directory)
        let url = try #require(URL(string: "https://example.com/ai.csv"))
        _ = store.addSource(url: url, format: .csv, field: nil)
        let (lists, _) = refresher([.failure(CancellationError()), ok(csv)], store: store)
        await lists.refreshAll()
        #expect(lists.rows[1].error == "The list has no \"\" column.")
    }

    @Test func namesEachFormat() throws {
        #expect(SourceFormat.allCases.map(\.label) == ["CSV", "Text, 1 name per line", "JSON"])
        #expect(try SourceFormat.csv.names(in: "artist\nAtomship", field: nil) == nil)
        #expect(try SourceFormat.json.names(in: "[]", field: nil) == nil)
    }

    @Test func addsAJSONListAndCountsEntriesWithoutAName() async throws {
        let body = Data(
            #"{"artists": [{"name": "The Velvet Sundown"}, {"name": null}, {"id": 3}, {"name": " Atomship "}]}"#.utf8)
        let (lists, _) = refresher([ok(body, etag: "j")])
        await lists.save(form("https://example.com/ai.json", .json))
        let added = try #require(lists.sources.last)
        #expect(added.format == .json)
        #expect(added.field == "$.artists[*].name")
        #expect(added.skipped == 2)
        #expect(lists.names == ["the velvet sundown", "atomship"])
        #expect(lists.rows.last?.details.first == ["example.com", "2 artists", "2 entries without a name"])

        let unchanged = HTTPResponse(status: 304, etag: "j", body: Data())
        let (relaunched, _) = refresher([.success(unchanged), .success(unchanged)])
        await relaunched.refreshAll()
        #expect(relaunched.sources.last?.skipped == 2)
        #expect(relaunched.rows.last?.details.first?.last == "2 entries without a name")
    }

    @Test func showsOneEntryWithoutAName() async {
        let (lists, _) = refresher([ok(Data(#"[{"name": "Atomship"}, {}]"#.utf8))])
        var json = form("https://example.com/ai.json", .json)
        json.field = "[].name"
        await lists.save(json)
        #expect(lists.rows.last?.details.first?.last == "1 entry without a name")
    }

    @Test func keepsTheNamesOfAJSONListThatFails() async throws {
        let entries = (0...SourceRefresher.maxEntries).map { #"{"name": "Example \#($0)"}"# }
        let tooMany = Data(#"{"artists": [\#(entries.joined(separator: ","))]}"#.utf8)
        let (lists, _) = refresher([
            ok(Data(#"{"artists": [{"name": "Atomship"}]}"#.utf8)), ok(tooMany), ok(Data("<!doctype html>".utf8)),
            ok(Data(#"{"names": []}"#.utf8)), ok(Data("not json".utf8)),
        ])
        lists.remove(id: 1)
        await lists.save(form("https://example.com/ai.json", .json))
        var errors: [String?] = []
        for _ in 1...4 {
            await lists.refreshAll()
            errors.append(lists.rows[0].error)
        }
        #expect(
            errors == [
                "The list has more than \(SourceRefresher.maxEntries.formatted()) names.",
                "The address returned a web page, not a list.",
                "The list has no \"$.artists[*].name\" field.", "The list isn't valid JSON.",
            ])
        #expect(lists.names == ["atomship"])
    }

    @Test func countsOnlyNamesAgainstTheCap() async {
        let unnamed = Array(repeating: #"{"name": null}"#, count: SourceRefresher.maxEntries)
        let list = Data(#"{"artists": [{"name": "Atomship"}, \#(unnamed.joined(separator: ","))]}"#.utf8)
        let (lists, _) = refresher([ok(list)])
        lists.remove(id: 1)
        await lists.save(form("https://example.com/ai.json", .json))
        #expect(lists.names == ["atomship"])
        #expect(lists.rows[0].error == nil)
    }

    @Test func treatsANewPathAsAnEdit() async throws {
        let (lists, _) = refresher([
            ok(Data(#"{"artists": [{"name": "Atomship"}]}"#.utf8)),
            ok(Data(#"{"list": [{"artist": "Smokey September"}]}"#.utf8)),
        ])
        lists.remove(id: 1)
        await lists.save(form("https://example.com/ai.json", .json))
        var edit = try #require(lists.form(for: lists.sources[0].id))
        #expect(edit.field == "$.artists[*].name")
        #expect(edit.fieldLabel == "Path")
        edit.field = " list[].artist "
        await lists.save(edit)
        #expect(lists.names == ["smokey september"])
        #expect(lists.sources[0].field == "list[].artist")
        #expect(log.events.count == 2)
    }

    @Test func choosesTheFormatFromTheAddress() {
        var form = SourceForm()
        #expect(form.fieldLabel == "Column")
        form.url = "https://example.com/AI.JSON"
        #expect(form.format == .json)
        #expect(form.field == "$.artists[*].name")
        form.url = " https://example.com/ai.txt?raw=1 "
        #expect(form.format == .lines)
        #expect(!form.needsField)
        form.url = "https://example.com/ai.csv"
        #expect(form.format == .csv)
        #expect(form.field == "artist")
        form.format = .lines
        form.url = "https://example.com/list"
        #expect(form.format == .lines)
        form.url = "https://example.com/ai.xml"
        #expect(form.format == .lines)
        form.url = "not a url"
        #expect(form.format == .lines)
        form.url = "https://example.com/main/ai.csv"
        form.format = .lines
        form.url = "https://example.com/master/ai.csv"
        #expect(form.format == .lines)
    }

    @Test func explainsWhatAJSONFormNeeds() {
        let (lists, _) = refresher([])
        var json = form("https://example.com/ai.json", .json)
        #expect(lists.problem(json) == nil)
        for path in ["", " ", "artists", "artists.name", "a..b[]", "a[0]"] {
            json.field = path
            #expect(lists.problem(json) == "Enter the path to the artist names, such as $.artists[*].name.")
        }
    }

    @Test func collectsABodyUpToTheLimit() async throws {
        func bytes() -> AsyncStream<UInt8> {
            AsyncStream { continuation in
                for byte in [1, 2, 3] as [UInt8] { continuation.yield(byte) }
                continuation.finish()
            }
        }
        #expect(try await HTTPBody.collect(bytes(), limit: 3) == Data([1, 2, 3]))
        await #expect(throws: HTTPBody.TooLargeError.self) { try await HTTPBody.collect(bytes(), limit: 2) }
    }
}

extension SourceRefresher {
    /// The rows of every section.
    var rows: [ListRow] { sections.flatMap(\.rows) }

    /// The form that edits the list with `id`, or nil.
    func form(for id: Int64?) -> SourceForm? { form(for: id.map(ListRowID.source)) }
}

extension ListSection {
    /// The registry's row, if any, then the lists.
    var rows: [ListRow] { (registry.map { [$0] } ?? []) + lists }
}
