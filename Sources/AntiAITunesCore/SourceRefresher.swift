import Foundation
import Observation

/// How a list file holds its names.
public enum SourceFormat: String, CaseIterable, Sendable {
    /// A CSV file with the names in a named column.
    case csv
    /// A text file with 1 name per line.
    case lines
    /// A JSON file with the names at a path, such as `artists[].name`.
    case json

    /// The format that the file at `address` usually has, from its extension, or nil.
    init?(address: String) {
        switch URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines))?.pathExtension.lowercased() {
        case "csv": self = .csv
        case "txt": self = .lines
        case "json": self = .json
        default: return nil
        }
    }

    /// The name the list form shows.
    public var label: String {
        switch self {
        case .csv: "CSV"
        case .lines: "Text, 1 name per line"
        case .json: "JSON"
        }
    }

    /// Returns the normalized names in `text`, without blank names, and how many JSON entries had no name.
    ///
    /// Returns nil when a CSV file has no column `field` or a JSON file has nothing at the path `field`. Throws when
    /// a JSON file is not valid JSON. In the
    /// `lines` format every other line counts, including lines that start with `#`, because real artist names do. A
    /// leading byte order mark is dropped, as Windows Notepad adds one.
    func names(in text: String, field: String?) throws -> (names: [String], skipped: Int)? {
        switch self {
        case .csv:
            CSVNames.parse(text, column: field ?? "").map { ($0, 0) }
        case .lines:
            (
                text.drop { $0 == "\u{FEFF}" }.split(whereSeparator: \.isNewline)
                    .map { Normalizer.normalize(String($0)) }.filter { !$0.isEmpty }, 0
            )
        case .json:
            try JSONNames.parse(text, path: field ?? "")
        }
    }
}

/// A subscribed AI-artist list, as last downloaded.
public struct Source: Equatable, Identifiable, Sendable {
    /// The list's row ID.
    public let id: Int64
    let url: URL
    let format: SourceFormat
    /// The CSV column or the JSON path that holds the names, or nil for the `lines` format.
    let field: String?
    var names: Set<String> = []
    /// How many entries of the last download had no name.
    var skipped = 0
    var etag: String?
    /// When a download last brought different names.
    var changedAt: Date?
    /// When the list host last answered, or nil before the first download.
    var checkedAt: Date?

    /// Whether `other` is the same list with the same address and format.
    func isSameList(as other: Source) -> Bool {
        id == other.id && url == other.url && format == other.format && field == other.field
    }
}

/// What the list sheet edits.
public struct SourceForm: Equatable, Identifiable, Sendable {
    /// The list being edited, or nil for a new one.
    public let id: Int64?
    /// The address as the user typed it.
    ///
    /// A new extension of `.csv`, `.txt` or `.json` sets the format, which the user can change afterwards. Other
    /// edits keep the format, so an edit of the rest of the address keeps the user's choice.
    public var url = "" {
        didSet {
            if let detected = SourceFormat(address: url), detected != SourceFormat(address: oldValue) {
                format = detected
            }
        }
    }
    /// How the file holds its names.
    public var format = SourceFormat.csv
    /// The CSV column that holds the names.
    var csvColumn = "artist"
    /// The JSON path to the names.
    var jsonPath = "artists[].name"

    /// A form for a new list.
    public init() { id = nil }

    init(_ source: Source) {
        id = source.id
        url = source.url.absoluteString
        format = source.format
        if let field = source.field { self.field = field }
    }

    /// The sheet title.
    public var title: String { id == nil ? "Add List" : "Edit List" }
    /// Whether the form shows the field that locates the names.
    public var needsField: Bool { format != .lines }
    /// The label of the field that locates the names.
    public var fieldLabel: String { format == .json ? "Path" : "Column" }
    /// The CSV column or the JSON path, whichever the format uses.
    public var field: String {
        get { format == .json ? jsonPath : csvColumn }
        set {
            if format == .json { jsonPath = newValue } else { csvColumn = newValue }
        }
    }
    /// The field to store: trimmed, or nil for the `lines` format.
    var storedField: String? { needsField ? field.trimmingCharacters(in: .whitespaces) : nil }
    /// The address as an `https` URL with a host, or nil.
    ///
    /// The scheme and host are lowercased, so the same list in other capitals counts as a duplicate.
    var address: URL? {
        guard var parts = URLComponents(string: url.trimmingCharacters(in: .whitespacesAndNewlines)),
            parts.scheme?.lowercased() == "https", parts.host?.isEmpty == false
        else { return nil }
        parts.scheme = "https"
        parts.host = parts.host?.lowercased()
        return parts.url
    }
}

/// A list as the Settings window shows it.
public struct SourceRow: Equatable, Identifiable, Sendable {
    /// The list's row ID.
    public let id: Int64
    /// The file name, or the host when the address has no path.
    public let title: String
    /// The host, the number of artists and the dates.
    public let detail: String
    /// Why the last refresh failed, or nil.
    public let error: String?
}

/// Keeps the subscribed AI-artist lists fresh.
///
/// Any failure keeps a list's stored names and records why it failed.
@MainActor
@Observable
public final class SourceRefresher {
    static let maxBytes = 10_000_000
    /// The most entries a list may have.
    ///
    /// A larger list fails, because cutting it short would drop names at random.
    static let maxEntries = 100_000
    /// The default list, CennoxX `SpotifyAiArtists.csv`, which migration `v3` adds to a new database.
    static let defaultURL = URL(
        string: "https://raw.githubusercontent.com/CennoxX/spotify-ai-blocker/main/SpotifyAiArtists.csv")!

    /// The lists, in the order the user added them.
    public private(set) var sources: [Source]
    /// Why the last refresh of each list failed, by list ID.
    ///
    /// Kept in memory only, because every launch refreshes.
    private(set) var errors: [Int64: String] = [:]
    /// Whether `refreshAll()` is running.
    public private(set) var isRefreshing = false
    /// Called after the names change.
    @ObservationIgnored public var onChange: @MainActor () -> Void = {}
    private let store: Store
    private let http: any HTTPClient
    private let clock: any TimeSource

    /// Creates a refresher that keeps the lists in `store`, and loads the stored lists.
    ///
    /// When the database cannot open, it keeps the default list in memory, so matching still works.
    public init(store: Store, http: any HTTPClient, clock: any TimeSource) {
        self.store = store
        self.http = http
        self.clock = clock
        sources =
            store.failure == nil
            ? store.sources() : [Source(id: 0, url: Self.defaultURL, format: .csv, field: "artist")]
    }

    /// The names on all lists.
    public var names: Set<String> { sources.reduce(into: []) { $0.formUnion($1.names) } }

    /// Whether any list failed its last refresh.
    public var hasErrors: Bool { !errors.isEmpty }

    /// The lists as the Settings window shows them.
    public var rows: [SourceRow] {
        sources.map { source in
            let host = source.url.host.map { [$0] } ?? []
            let file = source.url.lastPathComponent
            let skipped =
                switch source.skipped {
                case 0: [String]()
                case 1: ["1 entry without a name"]
                default: ["\(source.skipped.formatted()) entries without a name"]
                }
            let changed = source.changedAt.map { ["Changed \(MenuState.text($0))"] } ?? []
            let checked = source.checkedAt.map { "Checked \(MenuState.text($0))" } ?? "Not checked yet"
            return SourceRow(
                id: source.id, title: file == "/" || file.isEmpty ? host.joined() : file,
                detail: (host + [MenuState.count(source.names.count, "artist")] + skipped + changed + [checked]).joined(
                    separator: " · "),
                error: errors[source.id])
        }
    }

    /// The form that edits the list with `id`, or nil when there is no such list.
    public func form(for id: Int64?) -> SourceForm? {
        sources.first { $0.id == id }.map(SourceForm.init)
    }

    /// Why the form cannot be saved, or nil when it can.
    public func problem(_ form: SourceForm) -> String? {
        if store.failure != nil { return "Changes can't be saved, because the database didn't open." }
        guard let url = form.address else { return "Enter an address that starts with https://." }
        if form.format == .csv, form.storedField?.isEmpty == true {
            return "Enter the column that holds the artist names."
        }
        if form.format == .json, let path = form.storedField, JSONNames.steps(path) == nil {
            return "Enter the path to the artist names, such as artists[].name."
        }
        if sources.contains(where: { $0.url == url && $0.id != form.id }) { return "This list is already added." }
        return nil
    }

    /// Adds the list in `form`, or replaces the list it edits, then downloads it.
    ///
    /// An edit drops the list's names until the download succeeds. A form without changes only downloads the list
    /// again, keeps its names if that fails, and accepts a list that lost more than half its names.
    public func save(_ form: SourceForm) async {
        guard problem(form) == nil, let url = form.address else { return }
        if let old = sources.first(where: { $0.id == form.id }), old.url == url, old.format == form.format,
            old.field == form.storedField
        {
            return await refresh(old, acceptsFewer: true)
        }
        let id: Int64?
        if let edited = form.id {
            id = store.updateSource(id: edited, url: url, format: form.format, field: form.storedField) ? edited : nil
        } else {
            id = store.addSource(url: url, format: form.format, field: form.storedField)
        }
        guard let id else { return }
        let source = Source(id: id, url: url, format: form.format, field: form.storedField)
        if let index = sources.firstIndex(where: { $0.id == id }) {
            sources[index] = source
            errors[id] = nil
            onChange()
        } else {
            sources.append(source)
        }
        await refresh(source)
    }

    /// Removes the list with `id` and its names, or does nothing when `id` is nil.
    public func remove(id: Int64?) {
        guard let id else { return }
        store.removeSource(id: id)
        sources.removeAll { $0.id == id }
        errors[id] = nil
        onChange()
    }

    /// Downloads every list, unless a refresh of all lists already runs.
    public func refreshAll() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        for source in sources { await refresh(source) }
        isRefreshing = false
    }

    /// Refreshes all lists now and then every 24 hours, until the clock's sleep throws.
    public func run() async {
        repeat { await refreshAll() } while (try? await clock.sleep(seconds: 86_400)) != nil
    }

    func refresh(_ source: Source, acceptsFewer: Bool = false) async {
        // A list in a running refresh of all lists may have been edited or removed since that refresh started.
        guard let source = sources.first(where: { $0.isSameList(as: source) }) else { return }
        // The form allows only https, but a hand-edited database could hold any address.
        guard source.url.scheme == "https" else {
            errors[source.id] = "The address must start with https://."
            return
        }
        let outcome: Result<HTTPResponse, any Error>
        do {
            outcome = .success(try await http.get(source.url, etag: source.etag, maxBytes: Self.maxBytes))
        } catch {
            outcome = .failure(error)
        }
        // The user may have edited or removed the list during the download.
        guard let index = sources.firstIndex(where: { $0.isSameList(as: source) }) else { return }
        switch outcome {
        case .success(let response):
            errors[source.id] = apply(response, at: index, acceptsFewer: acceptsFewer)
        case .failure(let error) where error is HTTPBody.TooLargeError:
            errors[source.id] = "The list is larger than 10 MB."
        case .failure(let error):
            errors[source.id] = "Couldn't download the list: \(error.localizedDescription)"
        }
    }

    /// Stores what the list host answered, and returns why the list was not updated, or nil.
    private func apply(_ response: HTTPResponse, at index: Int, acceptsFewer: Bool) -> String? {
        let old = sources[index]
        switch response.status {
        case 304:
            sources[index].checkedAt = clock.now
            store.markChecked(id: old.id, at: clock.now)
            return nil
        case 200:
            let text = String(decoding: response.body, as: UTF8.self)
            // A web page usually means the address points to a page about the list, not to the file.
            let start = text.drop(while: { $0.isWhitespace || $0 == "\u{FEFF}" }).prefix(9).lowercased()
            if old.format != .csv, start.hasPrefix("<!doctype") || start.hasPrefix("<html") {
                return "The address returned a web page, not a list."
            }
            let parsed: (names: [String], skipped: Int)?
            do {
                parsed = try old.format.names(in: text, field: old.field)
            } catch {
                return "The list isn't valid JSON."
            }
            guard let list = parsed else {
                return "The list has no \"\(old.field ?? "")\" \(old.format == .json ? "field" : "column")."
            }
            guard list.names.count + list.skipped <= Self.maxEntries else {
                return "The list has more than \(Self.maxEntries.formatted()) entries."
            }
            let names = Set(list.names)
            guard !names.isEmpty else { return "The list is empty." }
            // A list that lost more than half its names is more likely broken than cleaned up.
            guard acceptsFewer || names.count * 2 >= old.names.count else {
                return "The list lost more than half its names, so the app kept the old ones. "
                    + "To use the smaller list, choose Edit List… and click Save."
            }
            sources[index].names = names
            sources[index].skipped = list.skipped
            sources[index].etag = response.etag
            sources[index].changedAt = names == old.names ? old.changedAt : clock.now
            sources[index].checkedAt = clock.now
            store.save(sources[index])
            if names != old.names { onChange() }
            return nil
        default:
            return response.status.map { "The server answered \($0)." } ?? "The server did not answer over HTTP."
        }
    }
}
