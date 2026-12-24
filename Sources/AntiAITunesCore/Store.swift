import Foundation
import GRDB
import Observation

/// The app's database: the subscribed AI lists, the user's decisions and the songs played.
///
/// It is the only type that touches the database. Names are stored normalized. History rows also keep the song's
/// name, artist and album as Music shows them.
@MainActor
@Observable
public final class Store {
    /// Why changes are not saved, or nil while the database works.
    public private(set) var failure: String?
    @ObservationIgnored let queue: DatabaseQueue?

    /// Creates a store in `directory` and brings its schema up to date.
    ///
    /// When the database cannot open, the store saves nothing and reads nothing, and `failure` says why.
    public init(directory: URL) {
        // Versions before 0.3.0 kept the default list in this file.
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("default-list.json"))
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let queue = try DatabaseQueue(path: directory.appendingPathComponent("db.sqlite").path)
            try Self.migrator.migrate(queue)
            self.queue = queue
        } catch {
            queue = nil
            failure = error.localizedDescription
        }
    }

    /// Returns the user's decisions, newest first.
    func decisions() -> [Decision] {
        let decisions = try? queue?.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM decision ORDER BY decidedAt DESC, id").map { row in
                Decision(
                    name: row["name"], label: row["label"], isAI: row["verdict"] as String == "skip",
                    decidedAt: row["decidedAt"], trackName: row["trackName"], trackAlbum: row["trackAlbum"])
            }
        }
        return decisions ?? []
    }

    /// Records each decision, in place of any earlier one for the same name.
    func decide(_ decisions: [Decision]) {
        write { db in
            let upsert = try db.makeStatement(
                sql: """
                    INSERT INTO decision (name, label, verdict, decidedAt, trackName, trackAlbum)
                      VALUES (?, ?, ?, ?, ?, ?)
                    ON CONFLICT (name) DO UPDATE
                      SET label = excluded.label, verdict = excluded.verdict, decidedAt = excluded.decidedAt,
                        trackName = excluded.trackName, trackAlbum = excluded.trackAlbum
                    """)
            for decision in decisions {
                try upsert.execute(
                    arguments: [
                        decision.name, decision.label, decision.isAI ? "skip" : "allow", decision.decidedAt,
                        decision.trackName, decision.trackAlbum,
                    ])
            }
        }
    }

    /// Removes the decision for `name`.
    func removeDecision(name: String) {
        write { try $0.execute(sql: "DELETE FROM decision WHERE name = ?", arguments: [name]) }
    }

    /// Returns every list with its names, in the order the user added them.
    func sources() -> [Source] {
        let sources = try? queue?.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM source ORDER BY id").compactMap { row -> Source? in
                guard let url = URL(string: row["url"]), let format = SourceFormat(rawValue: row["format"]) else {
                    return nil
                }
                let id: Int64 = row["id"]
                let names = try String.fetchSet(
                    db, sql: "SELECT name FROM listedArtist WHERE sourceId = ?", arguments: [id])
                return Source(
                    id: id, url: url, format: format, field: row["field"], isAddedByUser: row["isAddedByUser"],
                    names: names, skipped: row["skipped"], etag: row["etag"], changedAt: row["changedAt"],
                    checkedAt: row["checkedAt"])
            }
        }
        return sources ?? []
    }

    /// Adds a list and returns its ID, or nil when a list with `url` exists.
    ///
    /// `isAddedByUser` is false for a list that a registry's switch added.
    func addSource(url: URL, format: SourceFormat, field: String?, isAddedByUser: Bool = true) -> Int64? {
        write { db in
            try Int64.fetchOne(
                db,
                sql: """
                    INSERT INTO source (url, format, field, isAddedByUser) VALUES (?, ?, ?, ?)
                    ON CONFLICT (url) DO NOTHING RETURNING id
                    """, arguments: [url.absoluteString, format.rawValue, field, isAddedByUser])
        } ?? nil
    }

    /// Changes the list with `id` and drops its names and download state, in one transaction.
    ///
    /// Returns false when another list has `url`.
    func updateSource(id: Int64, url: URL, format: SourceFormat, field: String?) -> Bool {
        write { db in
            try db.execute(
                sql: """
                    UPDATE OR IGNORE source SET url = ?, format = ?, field = ?, skipped = 0, etag = NULL,
                      changedAt = NULL, checkedAt = NULL
                    WHERE id = ?
                    """, arguments: [url.absoluteString, format.rawValue, field, id])
            guard db.changesCount > 0 else { return false }
            try db.execute(sql: "DELETE FROM listedArtist WHERE sourceId = ?", arguments: [id])
            return true
        } ?? false
    }

    /// Removes the list with `id` and its names.
    func removeSource(id: Int64) {
        write { try $0.execute(sql: "DELETE FROM source WHERE id = ?", arguments: [id]) }
    }

    /// Stores a download of `source`: its names and download state, in one transaction.
    func save(_ source: Source) {
        write { db in
            try db.execute(
                sql: "UPDATE source SET skipped = ?, etag = ?, changedAt = ?, checkedAt = ? WHERE id = ?",
                arguments: [source.skipped, source.etag, source.changedAt, source.checkedAt, source.id])
            try db.execute(sql: "DELETE FROM listedArtist WHERE sourceId = ?", arguments: [source.id])
            let insert = try db.makeStatement(sql: "INSERT INTO listedArtist (sourceId, name) VALUES (?, ?)")
            for name in source.names { try insert.execute(arguments: [source.id, name]) }
        }
    }

    /// Records that the host of the list with `id` answered without changes.
    func markChecked(id: Int64, at date: Date) {
        write { try $0.execute(sql: "UPDATE source SET checkedAt = ? WHERE id = ?", arguments: [date, id]) }
    }

    /// Returns every registry with its lists, in the order the user added them.
    func registries() -> [Registry] {
        let registries = try? queue?.read { db in
            let lists = try Row.fetchAll(db, sql: "SELECT * FROM registryList ORDER BY position")
            return try Row.fetchAll(db, sql: "SELECT * FROM registry ORDER BY id").compactMap { row -> Registry? in
                guard let url = URL(string: row["url"]) else { return nil }
                let id: Int64 = row["id"]
                return Registry(
                    id: id, url: url, name: row["name"], etag: row["etag"], checkedAt: row["checkedAt"],
                    lists: lists.filter { $0["registryId"] == id }.compactMap(Self.registryList))
            }
        }
        return registries ?? []
    }

    private static func registryList(_ row: Row) -> RegistryList? {
        guard let url = URL(string: row["url"]), let homepage = URL(string: row["homepage"]),
            let format = SourceFormat(rawValue: row["format"]), let tier = ListTier(rawValue: row["tier"])
        else { return nil }
        let includes = try? JSONDecoder().decode([String].self, from: Data((row["includes"] as String).utf8))
        return RegistryList(
            id: row["id"], name: row["name"], url: url, format: format, field: row["field"], license: row["license"],
            attribution: row["attribution"], homepage: homepage, tier: tier, includes: includes ?? [],
            isEnabledByDefault: row["isEnabledByDefault"], isEnabledByUser: row["isEnabledByUser"])
    }

    /// Adds a registry and returns its ID, or nil when a registry with `url` exists.
    func addRegistry(url: URL) -> Int64? {
        write { db in
            try Int64.fetchOne(
                db, sql: "INSERT INTO registry (url) VALUES (?) ON CONFLICT (url) DO NOTHING RETURNING id",
                arguments: [url.absoluteString])
        } ?? nil
    }

    /// Changes the address of the registry with `id` and drops its download state.
    ///
    /// Its lists stay until the new address downloads.
    ///
    /// Returns false when another registry has `url`.
    func updateRegistry(id: Int64, url: URL) -> Bool {
        write { db in
            try db.execute(
                sql: "UPDATE OR IGNORE registry SET url = ?, etag = NULL, checkedAt = NULL WHERE id = ?",
                arguments: [url.absoluteString, id])
            return db.changesCount > 0
        } ?? false
    }

    /// Records whether the user added the list with `id`, or a registry's switch did.
    func setAddedByUser(_ isAddedByUser: Bool, id: Int64) {
        write {
            try $0.execute(sql: "UPDATE source SET isAddedByUser = ? WHERE id = ?", arguments: [isAddedByUser, id])
        }
    }

    /// Removes the registry with `id` and its lists.
    func removeRegistry(id: Int64) {
        write { try $0.execute(sql: "DELETE FROM registry WHERE id = ?", arguments: [id]) }
    }

    /// Stores a download of `registry`: its name, download state and lists, in one transaction.
    func save(_ registry: Registry) {
        write { db in
            try db.execute(
                sql: "UPDATE registry SET name = ?, etag = ?, checkedAt = ? WHERE id = ?",
                arguments: [registry.name, registry.etag, registry.checkedAt, registry.id])
            try db.execute(sql: "DELETE FROM registryList WHERE registryId = ?", arguments: [registry.id])
            let insert = try db.makeStatement(
                sql: """
                    INSERT INTO registryList (registryId, id, position, name, url, format, field, license, attribution,
                      homepage, tier, includes, isEnabledByDefault, isEnabledByUser)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """)
            for (position, list) in registry.lists.enumerated() {
                let includes = String(decoding: try JSONEncoder().encode(list.includes), as: UTF8.self)
                try insert.execute(arguments: [
                    registry.id, list.id, position, list.name, list.url.absoluteString, list.format.rawValue,
                    list.field, list.license, list.attribution, list.homepage.absoluteString, list.tier.rawValue,
                    includes, list.isEnabledByDefault, list.isEnabledByUser,
                ])
            }
        }
    }

    /// Records that the host of the registry with `id` answered without changes.
    func markRegistryChecked(id: Int64, at date: Date) {
        write { try $0.execute(sql: "UPDATE registry SET checkedAt = ? WHERE id = ?", arguments: [date, id]) }
    }

    /// Records the user's switch for the list `list` of the registry `registry`.
    func setEnabledByUser(_ isOn: Bool, registry: Int64, list: String) {
        write {
            try $0.execute(
                sql: "UPDATE registryList SET isEnabledByUser = ? WHERE registryId = ? AND id = ?",
                arguments: [isOn, registry, list])
        }
    }

    /// Records the user's choice to use every list of every registry.
    func enableAllLists() {
        write { try $0.execute(sql: "UPDATE registryList SET isEnabledByUser = 1") }
    }

    /// Records that `track` started playing, and returns the new row's ID.
    func addPlay(_ track: Track, at date: Date) -> Int64? {
        write { db in
            try db.execute(
                sql: "INSERT INTO play (playedAt, trackKey, name, artist, album) VALUES (?, ?, ?, ?, ?)",
                arguments: [date, track.key, track.name, track.artist, track.album])
            return db.lastInsertedRowID
        }
    }

    /// Records what the app did with the play with `id`, and the result of the dislike before a skip.
    ///
    /// A nil `dislike` means no attempt ran.
    func recordAction(play id: Int64?, action: MatchAction, dislike: Dislike?) {
        write {
            try $0.execute(
                sql: "UPDATE play SET action = ?, dislike = ? WHERE id = ?",
                arguments: [action.rawValue, dislike?.rawValue, id])
        }
    }

    /// Records that the play with `id` got a notification at `date`.
    func recordNotification(play id: Int64?, at date: Date) {
        write { try $0.execute(sql: "UPDATE play SET notifiedAt = ? WHERE id = ?", arguments: [date, id]) }
    }

    /// Returns how many notifications plays of the song with `trackKey` got since `date`.
    func notificationCount(trackKey: String, since date: Date) -> Int {
        let count = try? queue?.read {
            try Int.fetchOne(
                $0, sql: "SELECT count(*) FROM play WHERE trackKey = ? AND notifiedAt >= ?",
                arguments: [trackKey, date])
        }
        return count ?? 0
    }

    @discardableResult
    private func write<T>(_ updates: (Database) throws -> T) -> T? {
        do {
            return try queue?.write(updates)
        } catch {
            failure = error.localizedDescription
            return nil
        }
    }

    // A shipped migration never changes. Schema changes add a new one.
    static let migrator = {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.execute(
                sql: """
                    CREATE TABLE source (
                      id INTEGER PRIMARY KEY,
                      url TEXT NOT NULL UNIQUE,
                      etag TEXT,
                      changedAt TEXT,
                      checkedAt TEXT
                    ) STRICT;

                    CREATE TABLE listedArtist (
                      sourceId INTEGER NOT NULL REFERENCES source(id) ON DELETE CASCADE,
                      name TEXT NOT NULL,
                      PRIMARY KEY (sourceId, name)
                    ) STRICT, WITHOUT ROWID;

                    CREATE TABLE decision (
                      id INTEGER PRIMARY KEY,
                      name TEXT NOT NULL UNIQUE,
                      verdict TEXT NOT NULL CHECK (verdict IN ('allow', 'skip')),
                      decidedAt TEXT NOT NULL
                    ) STRICT;
                    """)
        }
        migrator.registerMigration("v2") { db in
            try db.execute(
                sql: """
                    CREATE TABLE play (
                      id INTEGER PRIMARY KEY,
                      playedAt TEXT NOT NULL,
                      trackKey TEXT NOT NULL,
                      name TEXT NOT NULL,
                      artist TEXT NOT NULL,
                      album TEXT NOT NULL,
                      action TEXT CHECK (action IN ('skip', 'pause', 'nothing')),
                      dislike TEXT CHECK (dislike IN ('accepted', 'ignored', 'failed')),
                      notifiedAt TEXT
                    ) STRICT;

                    CREATE INDEX playOnTrackKeyAndNotifiedAt ON play (trackKey, notifiedAt);
                    """)
        }
        migrator.registerMigration("v3") { db in
            // Existing lists are the default CSV list. A fresh install gets the default list once.
            try db.execute(
                sql: """
                    ALTER TABLE source ADD COLUMN format TEXT NOT NULL DEFAULT 'csv' CHECK (format IN ('csv', 'lines'));
                    ALTER TABLE source ADD COLUMN csvColumn TEXT;
                    UPDATE source SET csvColumn = 'artist';
                    INSERT INTO source (url, csvColumn)
                      SELECT 'https://raw.githubusercontent.com/CennoxX/spotify-ai-blocker/main/SpotifyAiArtists.csv', 'artist'
                      WHERE NOT EXISTS (SELECT 1 FROM source);
                    """)
        }
        migrator.registerMigration("v4") { db in
            // The name as Music shows it. Older decisions have none.
            try db.execute(sql: "ALTER TABLE decision ADD COLUMN label TEXT;")
        }
        migrator.registerMigration("v5") { db in
            // Widens the format check, which needs a new table. The migrator turns off foreign keys meanwhile, so
            // dropping the old table keeps the names in `listedArtist`.
            try db.execute(
                sql: """
                    CREATE TABLE newSource (
                      id INTEGER PRIMARY KEY,
                      url TEXT NOT NULL UNIQUE,
                      format TEXT NOT NULL CHECK (format IN ('csv', 'lines', 'json')),
                      field TEXT,
                      skipped INTEGER NOT NULL DEFAULT 0,
                      etag TEXT,
                      changedAt TEXT,
                      checkedAt TEXT
                    ) STRICT;

                    INSERT INTO newSource (id, url, format, field, etag, changedAt, checkedAt)
                      SELECT id, url, format, csvColumn, etag, changedAt, checkedAt FROM source;
                    DROP TABLE source;
                    ALTER TABLE newSource RENAME TO source;
                    """)
        }
        migrator.registerMigration("v6") { db in
            // Adds the default registry with the default list, so the registry owns the list. When the user removed
            // the default list, the registry's list starts off, so it stays removed.
            try db.execute(
                sql: """
                    CREATE TABLE registry (
                      id INTEGER PRIMARY KEY,
                      url TEXT NOT NULL UNIQUE,
                      name TEXT,
                      etag TEXT,
                      checkedAt TEXT
                    ) STRICT;

                    CREATE TABLE registryList (
                      registryId INTEGER NOT NULL REFERENCES registry(id) ON DELETE CASCADE,
                      id TEXT NOT NULL,
                      position INTEGER NOT NULL,
                      name TEXT NOT NULL,
                      url TEXT NOT NULL,
                      format TEXT NOT NULL CHECK (format IN ('csv', 'lines', 'json')),
                      field TEXT,
                      license TEXT NOT NULL,
                      attribution TEXT NOT NULL,
                      homepage TEXT NOT NULL,
                      tier TEXT NOT NULL CHECK (tier IN ('curated', 'heuristic')),
                      includes TEXT NOT NULL DEFAULT '[]',
                      isEnabledByDefault INTEGER NOT NULL CHECK (isEnabledByDefault IN (0, 1)),
                      isEnabledByUser INTEGER CHECK (isEnabledByUser IN (0, 1)),
                      PRIMARY KEY (registryId, id)
                    ) STRICT;

                    ALTER TABLE source ADD COLUMN isAddedByUser INTEGER NOT NULL DEFAULT 1
                      CHECK (isAddedByUser IN (0, 1));

                    INSERT INTO registry (url, name)
                      VALUES ('https://raw.githubusercontent.com/joaocarmo/anti-ai-tunes/main/lists/registry.json',
                        'Anti-AI Tunes');
                    INSERT INTO registryList (registryId, id, position, name, url, format, field, license, attribution,
                      homepage, tier, includes, isEnabledByDefault, isEnabledByUser)
                      SELECT id, 'cennoxx', 0, 'CennoxX',
                        'https://raw.githubusercontent.com/CennoxX/spotify-ai-blocker/main/SpotifyAiArtists.csv', 'csv',
                        'artist', 'MIT', 'CennoxX', 'https://github.com/CennoxX/spotify-ai-blocker', 'curated',
                        '["loved-music"]', 1,
                        CASE WHEN EXISTS (
                          SELECT 1 FROM source
                          WHERE url = 'https://raw.githubusercontent.com/CennoxX/spotify-ai-blocker/main/SpotifyAiArtists.csv'
                        ) THEN NULL ELSE 0 END
                      FROM registry;
                    UPDATE source SET isAddedByUser = 0
                      WHERE url = 'https://raw.githubusercontent.com/CennoxX/spotify-ai-blocker/main/SpotifyAiArtists.csv';
                    """)
        }
        migrator.registerMigration("v7") { db in
            // The song on **Mark as AI**. Earlier AI decisions take the latest play up to the decision, when that play
            // has the marked artist: the song the menu showed. Both columns keep the artist as Music showed it.
            try db.execute(
                sql: """
                    ALTER TABLE decision ADD COLUMN trackName TEXT;
                    ALTER TABLE decision ADD COLUMN trackAlbum TEXT;
                    UPDATE decision SET (trackName, trackAlbum) = (
                        SELECT name, album FROM play WHERE playedAt <= decision.decidedAt
                        ORDER BY playedAt DESC, id DESC LIMIT 1)
                      WHERE verdict = 'skip' AND label = (
                        SELECT artist FROM play WHERE playedAt <= decision.decidedAt
                        ORDER BY playedAt DESC, id DESC LIMIT 1);
                    """)
        }
        return migrator
    }()
}
