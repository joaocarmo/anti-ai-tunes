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
                    decidedAt: row["decidedAt"])
            }
        }
        return decisions ?? []
    }

    /// Records each decision, in place of any earlier one for the same name.
    func decide(_ decisions: [Decision]) {
        write { db in
            let upsert = try db.makeStatement(
                sql: """
                    INSERT INTO decision (name, label, verdict, decidedAt) VALUES (?, ?, ?, ?)
                    ON CONFLICT (name) DO UPDATE
                      SET label = excluded.label, verdict = excluded.verdict, decidedAt = excluded.decidedAt
                    """)
            for decision in decisions {
                try upsert.execute(
                    arguments: [decision.name, decision.label, decision.isAI ? "skip" : "allow", decision.decidedAt])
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
                    id: id, url: url, format: format, field: row["field"], names: names, skipped: row["skipped"],
                    etag: row["etag"], changedAt: row["changedAt"], checkedAt: row["checkedAt"])
            }
        }
        return sources ?? []
    }

    /// Adds a list and returns its ID, or nil when a list with `url` exists.
    func addSource(url: URL, format: SourceFormat, field: String?) -> Int64? {
        write { db in
            try Int64.fetchOne(
                db,
                sql: """
                    INSERT INTO source (url, format, field) VALUES (?, ?, ?)
                    ON CONFLICT (url) DO NOTHING RETURNING id
                    """, arguments: [url.absoluteString, format.rawValue, field])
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
        return migrator
    }()
}
