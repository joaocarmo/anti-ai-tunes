import Foundation
import GRDB
import Testing

@testable import AntiAITunesCore

@MainActor
struct StoreTests {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let url = URL(string: "https://example.com/ai.txt")!
    let date = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func createsAValidSchemaOnce() throws {
        let store = Store(directory: directory)
        #expect(store.failure == nil)
        try store.queue?.read { try $0.checkForeignKeys() }
        #expect(Store(directory: directory).failure == nil)
    }

    @Test func keepsDecisionsAcrossLaunches() {
        let store = Store(directory: directory)
        #expect(store.decisions().isEmpty)
        let ai = Decision(
            name: "the velvet sundown", label: "The Velvet Sundown", isAI: true, decidedAt: date,
            trackName: "Dust on the Wind", trackAlbum: "Floating on Echoes")
        let allowed = Decision(name: "atomship", label: nil, isAI: false, decidedAt: date.addingTimeInterval(1))
        store.decide([ai, allowed])
        #expect(Store(directory: directory).decisions() == [allowed, ai])
        let flipped = Decision(
            name: "the velvet sundown", label: "THE VELVET SUNDOWN", isAI: false, decidedAt: date.addingTimeInterval(2))
        store.decide([flipped])
        #expect(store.decisions() == [flipped, allowed])
        store.removeDecision(name: "atomship")
        #expect(Store(directory: directory).decisions() == [flipped])
    }

    @Test func keepsTheDecisionsOfAnOlderDatabase() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let queue = try DatabaseQueue(path: directory.appendingPathComponent("db.sqlite").path)
            try Store.migrator.migrate(queue, upTo: "v3")
            try queue.write {
                try $0.execute(
                    sql: "INSERT INTO decision (name, verdict, decidedAt) VALUES ('atomship', 'allow', ?)",
                    arguments: [date])
            }
        }
        #expect(
            Store(directory: directory).decisions() == [
                Decision(name: "atomship", label: nil, isAI: false, decidedAt: date)
            ])
    }

    @Test func fillsTheSongOfOlderAIDecisionsFromTheHistory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let queue = try DatabaseQueue(path: directory.appendingPathComponent("db.sqlite").path)
            try Store.migrator.migrate(queue, upTo: "v6")
            try queue.write { db in
                for (offset, name, artist) in [
                    (-60, "Older Song", "Example Artist"), (-10, "Example Song", "Example Artist"),
                    (10, "Later Song", "Example Artist"),
                ] {
                    try db.execute(
                        sql: "INSERT INTO play (playedAt, trackKey, name, artist, album) VALUES (?, '', ?, ?, ?)",
                        arguments: [date.addingTimeInterval(Double(offset)), name, artist, "Example Album"])
                }
                for (offset, name, label, verdict) in [
                    (0, "example artist", "Example Artist", "skip"), (1, "example duo", "Example Artist", "allow"),
                    (100, "other artist", "Other Artist", "skip"), (-100, "early artist", "Early Artist", "skip"),
                ] {
                    try db.execute(
                        sql: "INSERT INTO decision (name, label, verdict, decidedAt) VALUES (?, ?, ?, ?)",
                        arguments: [name, label, verdict, date.addingTimeInterval(Double(offset))])
                }
            }
        }
        let songs = Store(directory: directory).decisions().map { [$0.name, $0.trackName, $0.trackAlbum] }
        #expect(
            songs == [
                ["other artist", nil, nil], ["example duo", nil, nil],
                ["example artist", "Example Song", "Example Album"], ["early artist", nil, nil],
            ])
    }

    @Test func addsSavesReplacesChecksAndRemovesALists() throws {
        let store = Store(directory: directory)
        let id = try #require(store.addSource(url: url, format: .lines, field: nil))
        #expect(store.addSource(url: url, format: .csv, field: "artist") == nil)
        let list = Source(
            id: id, url: url, format: .lines, field: nil, names: ["atomship", "smokey september"], etag: "e",
            changedAt: date, checkedAt: date)
        store.save(list)
        #expect(Store(directory: directory).sources().last == list)

        var smaller = list
        smaller.names = ["the velvet sundown"]
        smaller.changedAt = nil
        store.save(smaller)
        store.markChecked(id: id, at: date.addingTimeInterval(60))
        smaller.checkedAt = date.addingTimeInterval(60)
        #expect(store.sources().last == smaller)

        let other = try #require(URL(string: "https://example.com/ai.csv"))
        #expect(store.updateSource(id: id, url: other, format: .csv, field: "name"))
        #expect(store.sources().last == Source(id: id, url: other, format: .csv, field: "name"))
        #expect(!store.updateSource(id: id, url: try #require(store.sources().first).url, format: .csv, field: "a"))
        store.removeSource(id: id)
        #expect(store.sources().map(\.id) == [1])
    }

    @Test func addsTheDefaultListOnlyToANewDatabase() throws {
        let store = Store(directory: directory)
        let defaultList = try #require(store.sources().first)
        #expect(defaultList.url.absoluteString.hasSuffix("/CennoxX/spotify-ai-blocker/main/SpotifyAiArtists.csv"))
        #expect(defaultList.format == .csv)
        #expect(defaultList.field == "artist")
        #expect(defaultList.checkedAt == nil)
        store.removeSource(id: defaultList.id)
        #expect(Store(directory: directory).sources().isEmpty)
    }

    @Test func keepsTheListsOfAnOlderDatabase() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let queue = try DatabaseQueue(path: directory.appendingPathComponent("db.sqlite").path)
            try Store.migrator.migrate(queue, upTo: "v2")
            try queue.write {
                try $0.execute(sql: "INSERT INTO source (url, checkedAt) VALUES (?, ?)", arguments: [url, date])
                try $0.execute(sql: "INSERT INTO listedArtist (sourceId, name) VALUES (1, 'atomship')")
            }
        }
        let lists = Store(directory: directory).sources()
        #expect(
            lists == [Source(id: 1, url: url, format: .csv, field: "artist", names: ["atomship"], checkedAt: date)])
    }

    @Test func keepsTheListsAndNamesWhenTheFormatCheckWidens() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let queue = try DatabaseQueue(path: directory.appendingPathComponent("db.sqlite").path)
            try Store.migrator.migrate(queue, upTo: "v4")
            try queue.write {
                try $0.execute(
                    sql: """
                        INSERT INTO source (url, format, csvColumn, etag, changedAt, checkedAt)
                          VALUES (?, 'lines', NULL, 'e', ?, ?)
                        """, arguments: [url, date, date])
                try $0.execute(sql: "INSERT INTO listedArtist (sourceId, name) VALUES (1, 'atomship'), (2, 'x')")
            }
        }
        let store = Store(directory: directory)
        #expect(store.failure == nil)
        let lists = store.sources()
        #expect(lists.map(\.field) == ["artist", nil])
        #expect(lists.first?.names == ["atomship"])
        #expect(
            lists.last
                == Source(
                    id: 2, url: url, format: .lines, field: nil, names: ["x"], etag: "e", changedAt: date,
                    checkedAt: date))
        try store.queue?.read { try $0.checkForeignKeys() }
        store.removeSource(id: 2)
        let names = try store.queue?.read { try String.fetchAll($0, sql: "SELECT name FROM listedArtist") }
        #expect(names == ["atomship"])
    }

    @Test func letsTheDefaultRegistryOwnTheDefaultList() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let queue = try DatabaseQueue(path: directory.appendingPathComponent("db.sqlite").path)
            try Store.migrator.migrate(queue, upTo: "v5")
            try queue.write { try $0.execute(sql: "INSERT INTO listedArtist (sourceId, name) VALUES (1, 'atomship')") }
        }
        let store = Store(directory: directory)
        #expect(store.failure == nil)
        let source = try #require(store.sources().first)
        #expect(!source.isAddedByUser)
        #expect(source.names == ["atomship"])
        let registry = try #require(store.registries().first)
        #expect(registry.url.absoluteString == defaultRegistryURL)
        #expect(registry.lists.map(\.url) == [source.url])
        #expect(registry.lists.map(\.isEnabledByUser) == [nil])
        #expect(registry.lists.map(\.isOn) == [true])
        try store.queue?.read { try $0.checkForeignKeys() }
    }

    @Test func keepsTheDefaultListOffWhenTheUserRemovedIt() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let queue = try DatabaseQueue(path: directory.appendingPathComponent("db.sqlite").path)
            try Store.migrator.migrate(queue, upTo: "v5")
            try queue.write {
                try $0.execute(sql: "DELETE FROM source")
                try $0.execute(sql: "INSERT INTO source (url, format) VALUES (?, 'lines')", arguments: [url])
            }
        }
        let store = Store(directory: directory)
        #expect(store.sources().map(\.isAddedByUser) == [true])
        #expect(store.registries().first?.lists.map(\.isEnabledByUser) == [false])
    }

    @Test func storesChangesAndRemovesRegistries() throws {
        let store = Store(directory: directory)
        let address = try #require(URL(string: "https://example.com/registry.json"))
        let id = try #require(store.addRegistry(url: address))
        #expect(store.addRegistry(url: address) == nil)
        let list = RegistryList(
            id: "a", name: "List A", url: url, format: .lines, field: nil, license: "MIT", attribution: "Example",
            homepage: address, tier: .heuristic, includes: ["b"], isEnabledByDefault: false, isEnabledByUser: true)
        let registry = Registry(id: id, url: address, name: "Example", etag: "e", checkedAt: date, lists: [list])
        store.save(registry)
        #expect(store.registries().last == registry)
        store.setEnabledByUser(false, registry: id, list: "a")
        #expect(store.registries().last?.lists.map(\.isEnabledByUser) == [false])
        store.enableAllLists()
        #expect(store.registries().flatMap(\.lists).map(\.isEnabledByUser) == [true, true])
        let later = date.addingTimeInterval(60)
        store.markRegistryChecked(id: id, at: later)
        #expect(store.registries().last?.checkedAt == later)
        #expect(!store.updateRegistry(id: id, url: try #require(URL(string: defaultRegistryURL))))
        let other = try #require(URL(string: "https://example.org/registry.json"))
        #expect(store.updateRegistry(id: id, url: other))
        var moved = registry
        moved.url = other
        moved.etag = nil
        moved.checkedAt = nil
        moved.lists[0].isEnabledByUser = true
        #expect(store.registries().last == moved)
        store.save(registry)
        store.removeRegistry(id: id)
        #expect(store.registries().map(\.id) == [1])
        let queue = try #require(store.queue)
        #expect(try queue.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM registryList") } == 1)
    }

    @Test func skipsRegistriesAndListsWithoutAValidAddress() throws {
        let store = Store(directory: directory)
        try store.queue?.write {
            try $0.execute(sql: "INSERT INTO registry (url) VALUES ('')")
            try $0.execute(
                sql: """
                    INSERT INTO registryList (registryId, id, position, name, url, format, license, attribution,
                      homepage, tier, includes, isEnabledByDefault)
                    VALUES (1, 'bad', 1, 'Bad', '', 'lines', 'MIT', 'Example', 'https://example.com', 'curated', '[]', 0),
                      (1, 'odd', 2, 'Odd', 'https://example.com/odd.txt', 'lines', 'MIT', 'Example',
                        'https://example.com', 'curated', 'not json', 0)
                    """)
        }
        #expect(store.registries().map(\.id) == [1])
        #expect(store.registries().first?.lists.map(\.id) == ["cennoxx", "odd"])
        #expect(store.registries().first?.lists.last?.includes == [])
        #expect(throws: DatabaseError.self) {
            try store.queue?.write {
                try $0.execute(sql: "UPDATE registryList SET tier = 'guess'")
            }
        }
    }

    @Test func recordsPlaysAndCountsTheirNotifications() throws {
        let store = Store(directory: directory)
        let track = Track(name: "Dust on the Wind", artist: "The Velvet Sundown", album: "Floating on Echoes")
        let first = try #require(store.addPlay(track, at: date))
        let second = store.addPlay(track, at: date.addingTimeInterval(60))
        #expect(store.notificationCount(trackKey: track.key, since: date) == 0)
        store.recordAction(play: second, action: .skip, dislike: .failed)
        store.recordNotification(play: first, at: date.addingTimeInterval(120))
        store.recordNotification(play: second, at: date.addingTimeInterval(60))
        #expect(store.notificationCount(trackKey: track.key, since: date) == 2)
        #expect(store.notificationCount(trackKey: track.key, since: date.addingTimeInterval(61)) == 1)
        #expect(store.notificationCount(trackKey: "other", since: date) == 0)
        let skipped = try store.queue?.read {
            try String.fetchOne($0, sql: "SELECT action || ' ' || dislike FROM play WHERE id = ?", arguments: [second])
        }
        #expect(skipped == "skip failed")
    }

    @Test func skipsAListWithoutAValidAddress() throws {
        let store = Store(directory: directory)
        try store.queue?.write { try $0.execute(sql: "INSERT INTO source (url, format) VALUES ('', 'csv')") }
        #expect(store.sources().map(\.id) == [1])
        #expect(throws: DatabaseError.self) {
            try store.queue?.write { try $0.execute(sql: "INSERT INTO source (url, format) VALUES ('x', 'xml')") }
        }
    }

    @Test func enforcesTheSchema() throws {
        let store = Store(directory: directory)
        store.save(Source(id: 1, url: url, format: .csv, field: "artist", names: ["atomship"], checkedAt: date))
        let queue = try #require(store.queue)
        #expect(throws: DatabaseError.self) {
            try queue.write {
                try $0.execute(
                    sql: "INSERT INTO decision (name, verdict, decidedAt) VALUES ('the velvet sundown', 'maybe', 'd')")
            }
        }
        #expect(throws: DatabaseError.self) {
            try queue.write {
                try $0.execute(
                    sql:
                        "INSERT INTO play (playedAt, trackKey, name, artist, album, action) VALUES ('d', 'k', 'n', 'a', 'b', 'maybe')"
                )
            }
        }
        #expect(throws: DatabaseError.self) {
            try queue.write {
                try $0.execute(sql: "INSERT INTO listedArtist (sourceId, name) VALUES (999, 'atomship')")
            }
        }
        try queue.write { try $0.execute(sql: "DELETE FROM source") }
        #expect(try queue.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM listedArtist") } == 0)
    }

    @Test func deletesTheOldListFile() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let old = directory.appendingPathComponent("default-list.json")
        try Data("{}".utf8).write(to: old)
        _ = Store(directory: directory)
        #expect(!FileManager.default.fileExists(atPath: old.path))
    }

    @Test func worksWithoutSavingWhenTheDatabaseCannotOpen() throws {
        try Data().write(to: directory)
        let store = Store(directory: directory)
        #expect(store.failure != nil)
        store.allow(["the velvet sundown"], at: date)
        #expect(store.addSource(url: url, format: .lines, field: nil) == nil)
        #expect(!store.updateSource(id: 1, url: url, format: .lines, field: nil))
        #expect(store.allowed().isEmpty)
        #expect(store.sources().isEmpty)
        #expect(store.registries().isEmpty)
        #expect(store.addRegistry(url: url) == nil)
        #expect(!store.updateRegistry(id: 1, url: url))
        let track = Track(name: "Dust on the Wind", artist: "The Velvet Sundown", album: "Floating on Echoes")
        #expect(store.addPlay(track, at: date) == nil)
        #expect(store.notificationCount(trackKey: track.key, since: date) == 0)
    }

    @Test func reportsAFailedWrite() throws {
        let store = Store(directory: directory)
        try store.queue?.write { try $0.execute(sql: "DROP TABLE decision") }
        store.allow(["the velvet sundown"], at: date)
        #expect(store.failure != nil)
    }
}
