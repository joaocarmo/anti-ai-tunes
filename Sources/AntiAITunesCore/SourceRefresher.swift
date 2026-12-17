import Foundation
import Observation

/// How a list file holds its names.
public enum SourceFormat: String, CaseIterable, Decodable, Sendable {
    /// A CSV file with the names in a named column.
    case csv
    /// A text file with 1 name per line.
    case lines
    /// A JSON file with the names at a JSONPath, such as `$.artists[*].name`.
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
    /// Whether the user added the list by its address.
    ///
    /// False for a list that a registry's switch added.
    var isAddedByUser = true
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
    var jsonPath = "$.artists[*].name"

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
    var address: URL? { URL.httpsAddress(url) }
}

/// What a row in the Lists pane stands for.
public enum ListRowID: Hashable, Sendable {
    /// A list the user added by its address.
    case source(Int64)
    /// A registry.
    case registry(Int64)
    /// A list that a registry names.
    case entry(registry: Int64, list: String)
}

/// A row in the Lists pane.
public struct ListRow: Equatable, Identifiable, Sendable {
    /// What the row stands for.
    public let id: ListRowID
    /// The list's or registry's name, or the file name or host of its address.
    public let title: String
    /// The host, the counts, the licence and the dates.
    public let detail: String
    /// Why the last refresh failed, or nil.
    public let error: String?
    /// A hint about the list, or nil.
    public var note: String?
    /// Whether a registry's list is on, or nil for other rows.
    public var isOn: Bool?
    /// The page about a registry's list, or nil for other rows.
    public var homepage: URL?
}

/// A group of rows in the Lists pane: a registry and its lists, or the lists the user added.
public struct ListSection: Equatable, Identifiable, Sendable {
    /// The registry's ID, or nil for the lists the user added.
    public let id: Int64?
    /// The section header, or nil.
    public let title: String?
    /// The registry's row, or nil for the lists the user added.
    public let registry: ListRow?
    /// The rows of the lists.
    public let lists: [ListRow]
}

/// What removing the selected row asks.
public struct Removal: Equatable, Sendable {
    /// The question.
    public let title: String
    /// What removing does.
    public let message: String
    /// Whether the selected row can be removed and edited.
    public let canChange: Bool
}

/// Keeps the subscribed AI-artist lists fresh.
///
/// Any failure keeps a list's stored names and records why it failed.
@MainActor
@Observable
public final class SourceRefresher {
    /// The largest list download, in bytes.
    static let maxBytes = 32_000_000
    static let maxRegistryBytes = 1_000_000
    /// The most names a list may have.
    ///
    /// Entries without a name don't count. A larger list fails, because cutting it short would drop names at random.
    static let maxEntries = 100_000
    /// The default list, CennoxX `SpotifyAiArtists.csv`, which migration `v3` adds to a new database.
    static let defaultURL = URL(
        string: "https://raw.githubusercontent.com/CennoxX/spotify-ai-blocker/main/SpotifyAiArtists.csv")!

    /// The lists, in the order they were added.
    public private(set) var sources: [Source]
    /// The registries, in the order the user added them.
    private(set) var registries: [Registry]
    /// Why the last refresh of each registry failed, by registry ID.
    private(set) var registryErrors: [Int64: String] = [:]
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

    /// Creates a refresher that keeps the lists and registries in `store`, and loads them.
    ///
    /// When the database cannot open, it keeps the default list in memory, so matching still works.
    public init(store: Store, http: any HTTPClient, clock: any TimeSource) {
        self.store = store
        self.http = http
        self.clock = clock
        sources =
            store.failure == nil
            ? store.sources() : [Source(id: 0, url: Self.defaultURL, format: .csv, field: "artist")]
        registries = store.registries()
    }

    /// The names on all lists.
    public var names: Set<String> { sources.reduce(into: []) { $0.formUnion($1.names) } }

    /// Whether any list or registry failed its last refresh.
    public var hasErrors: Bool { !errors.isEmpty || !registryErrors.isEmpty }

    /// The Lists pane: each registry with its lists, then the lists the user added.
    public var sections: [ListSection] {
        let registrySections = registries.map { registry in
            ListSection(
                id: registry.id, title: nil, registry: row(registry),
                lists: registry.lists.map { row($0, of: registry) })
        }
        let added = ListSection(
            id: nil, title: "Your Lists", registry: nil, lists: sources.filter(\.isAddedByUser).map(row))
        return registrySections + (added.lists.isEmpty ? [] : [added])
    }

    private func row(_ source: Source) -> ListRow {
        let host = source.url.host.map { [$0] } ?? []
        let file = source.url.lastPathComponent
        let skipped =
            switch source.skipped {
            case 0: [String]()
            case 1: ["1 entry without a name"]
            default: ["\(source.skipped.formatted()) entries without a name"]
            }
        let changed = source.changedAt.map { ["Changed \(MenuState.text($0))"] } ?? []
        return ListRow(
            id: .source(source.id), title: file == "/" || file.isEmpty ? host.joined() : file,
            detail: (host + [MenuState.count(source.names.count, "artist")] + skipped + changed + [
                Self.checked(source.checkedAt)
            ]).joined(separator: " · "),
            error: errors[source.id])
    }

    private func row(_ registry: Registry) -> ListRow {
        let host = registry.url.host.map { [$0] } ?? []
        return ListRow(
            id: .registry(registry.id), title: registry.name ?? host.joined(),
            detail: (host + [MenuState.count(registry.lists.count, "list"), Self.checked(registry.checkedAt)]).joined(
                separator: " · "),
            error: registryErrors[registry.id])
    }

    private func row(_ list: RegistryList, of registry: Registry) -> ListRow {
        let source = list.isOn ? sources.first { $0.url == list.url } : nil
        let artists = source.map { [MenuState.count($0.names.count, "artist")] } ?? []
        let tier = list.tier == .heuristic ? ["Rule-based"] : []
        let included =
            list.isOn ? list.includes.compactMap { id in registry.lists.first { $0.id == id && $0.isOn } } : []
        let note = included.map { "Already includes \($0.name), which is also on." }.joined(separator: " ")
        return ListRow(
            id: .entry(registry: registry.id, list: list.id), title: list.name,
            detail: ((list.url.host.map { [$0] } ?? []) + artists + tier + [list.license, list.attribution]).joined(
                separator: " · "),
            error: source.flatMap { errors[$0.id] }, note: note.isEmpty ? nil : note, isOn: list.isOn,
            homepage: list.homepage)
    }

    private static func checked(_ date: Date?) -> String {
        date.map { "Checked \(MenuState.text($0))" } ?? "Not checked yet"
    }

    /// The form that edits the list the user added with `id`, or nil for any other row.
    public func form(for id: ListRowID?) -> SourceForm? {
        userSource(for: id).map(SourceForm.init)
    }

    /// The form that edits the registry with `id`, or nil for any other row.
    public func registryForm(for id: ListRowID?) -> RegistryForm? {
        guard case .registry(let id) = id else { return nil }
        return registries.first { $0.id == id }.map(RegistryForm.init)
    }

    /// Whether the registry's list that is on and serves the address of `source` reads it with the same format and
    /// field, so it can take the list over with its names.
    private func takesOver(_ source: Source) -> Bool {
        guard let list = registries.flatMap(\.lists).first(where: { $0.isOn && $0.url == source.url }) else {
            return false
        }
        return list.format == source.format && list.field == source.field
    }

    /// The list the user added in the row with `id`, or nil for any other row.
    private func userSource(for id: ListRowID?) -> Source? {
        guard case .source(let id) = id else { return nil }
        return sources.first { $0.id == id && $0.isAddedByUser }
    }

    /// What removing the row with `id` asks.
    ///
    /// A registry's list has only its switch.
    public func removal(for id: ListRowID?) -> Removal {
        if let source = userSource(for: id), takesOver(source) {
            return Removal(
                title: "Remove this list?",
                message: "A registry's list that is on has the same address, so the list moves to that registry.",
                canChange: true)
        }
        if form(for: id) != nil {
            return Removal(
                title: "Remove this list?", message: "The app stops skipping the artists that only this list names.",
                canChange: true)
        }
        if registryForm(for: id) != nil {
            return Removal(
                title: "Remove this registry?",
                message: "Its lists and your switches for them go. To get them back, add the registry again.",
                canChange: true)
        }
        return Removal(title: "Remove", message: "", canChange: false)
    }

    /// Why the form cannot be saved, or nil when it can.
    public func problem(_ form: SourceForm) -> String? {
        if store.failure != nil { return "Changes can't be saved, because the database didn't open." }
        guard let url = form.address else { return "Enter an address that starts with https://." }
        if form.format == .csv, form.storedField?.isEmpty == true {
            return "Enter the column that holds the artist names."
        }
        if form.format == .json, let path = form.storedField, JSONNames.segments(path) == nil {
            return "Enter the path to the artist names, such as $.artists[*].name."
        }
        if sources.contains(where: { $0.url == url && $0.id != form.id }) { return "This list is already added." }
        return nil
    }

    /// Adds the list in `form`, or replaces the list it edits, then downloads it.
    ///
    /// An edit drops the list's names until the download succeeds. A form without changes only downloads the list
    /// again, keeps its names if that fails, and accepts a list that lost more than half its names. An address the
    /// user's list no longer holds goes to a registry's list that is on, if any.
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
        await syncAndDownload()
    }

    /// Removes the list with `id` and its names, or does nothing when `id` is nil.
    func remove(id: Int64?) {
        guard let id else { return }
        store.removeSource(id: id)
        sources.removeAll { $0.id == id }
        errors[id] = nil
        onChange()
    }

    /// Removes the list the user added or the registry in the row with `id`, then matches the lists to the
    /// switches that are left.
    public func remove(_ id: ListRowID?) async {
        if let source = userSource(for: id) {
            if takesOver(source), let index = sources.firstIndex(where: { $0.id == source.id }) {
                // A registry's list that is on takes the list over, with its names.
                sources[index].isAddedByUser = false
                store.setAddedByUser(false, id: source.id)
            } else {
                remove(id: source.id)
            }
        } else if registryForm(for: id) != nil, case .registry(let id) = id {
            store.removeRegistry(id: id)
            registries.removeAll { $0.id == id }
            registryErrors[id] = nil
        }
        await syncAndDownload()
    }

    /// Why the registry form cannot be saved, or nil when it can.
    public func problem(_ form: RegistryForm) -> String? {
        if store.failure != nil { return "Changes can't be saved, because the database didn't open." }
        guard let url = URL.httpsAddress(form.url) else { return "Enter an address that starts with https://." }
        if registries.contains(where: { $0.url == url && $0.id != form.id }) {
            return "This registry is already added."
        }
        return nil
    }

    /// Adds the registry in `form`, or changes the address of the registry it edits, then downloads it and its
    /// lists that are on.
    ///
    /// A new address keeps the registry's lists until it downloads. The user's switches then carry over to the lists
    /// with the same ID. A form without changes only downloads the registry again.
    public func save(_ form: RegistryForm) async {
        guard problem(form) == nil, let url = URL.httpsAddress(form.url) else { return }
        var registry = Registry(id: 0, url: url)
        if let old = registries.first(where: { $0.id == form.id }), old.url == url {
            registry = old
        } else {
            let id: Int64?
            if let edited = form.id {
                id = store.updateRegistry(id: edited, url: url) ? edited : nil
            } else {
                id = store.addRegistry(url: url)
            }
            guard let id else { return }
            if let index = registries.firstIndex(where: { $0.id == id }) {
                registries[index].url = url
                registries[index].etag = nil
                registries[index].checkedAt = nil
                registryErrors[id] = nil
                registry = registries[index]
            } else {
                registry = Registry(id: id, url: url)
                registries.append(registry)
            }
        }
        await refresh(registry)
        await syncAndDownload()
    }

    /// Turns the registry's list in the row with `id` on or off, as the user's choice, then downloads the list or
    /// drops its names.
    ///
    /// Turning a list on downloads it again and accepts it if it lost more than half its names, as saving an
    /// unchanged list does. This also holds when another registry's switch already uses its address.
    public func setOn(_ id: ListRowID, isOn: Bool) async {
        guard case .entry(let registryID, let listID) = id,
            let index = registries.firstIndex(where: { $0.id == registryID }),
            let list = registries[index].lists.firstIndex(where: { $0.id == listID })
        else { return }
        registries[index].lists[list].isEnabledByUser = isOn
        store.setEnabledByUser(isOn, registry: registryID, list: listID)
        let url = registries[index].lists[list].url
        let downloads = sync()
        for source in downloads { await refresh(source) }
        if isOn, let source = sources.first(where: { $0.url == url }),
            !downloads.contains(where: { $0.id == source.id })
        {
            await refresh(source, acceptsFewer: true)
        }
    }

    /// Turns on every list of every registry, as the user's choice, then downloads them.
    ///
    /// Lists that a registry adds later start at the registry's default.
    public func useAllLists() async {
        for index in registries.indices {
            for list in registries[index].lists.indices { registries[index].lists[list].isEnabledByUser = true }
        }
        store.enableAllLists()
        await syncAndDownload()
    }

    /// Downloads every registry, then every list, unless a refresh of all lists already runs.
    ///
    /// A registry that fails keeps its stored lists, so the lists still download.
    public func refreshAll() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        for registry in registries { await refresh(registry) }
        sync()
        for source in sources { await refresh(source) }
        isRefreshing = false
    }

    private func syncAndDownload() async {
        for source in sync() { await refresh(source) }
    }

    /// Matches the lists to the registries' switches, and returns the lists to download.
    ///
    /// Each address that is on gets 1 list, with the format and field of the first registry that names it. A list
    /// the user added counts for its address. A registry's change to the format or field acts as an edit. Lists
    /// that a switch added and that no registry turns on any more go.
    @discardableResult
    func sync() -> [Source] {
        let wanted = registries.flatMap(\.lists).filter(\.isOn)
        var downloads: [Source] = []
        for source in sources where !source.isAddedByUser {
            guard let list = wanted.first(where: { $0.url == source.url }) else {
                remove(id: source.id)
                continue
            }
            guard list.format != source.format || list.field != source.field,
                store.updateSource(id: source.id, url: list.url, format: list.format, field: list.field),
                let index = sources.firstIndex(where: { $0.id == source.id })
            else { continue }
            sources[index] = Source(
                id: source.id, url: list.url, format: list.format, field: list.field, isAddedByUser: false)
            errors[source.id] = nil
            onChange()
            downloads.append(sources[index])
        }
        for list in wanted where !sources.contains(where: { $0.url == list.url }) {
            if let id = store.addSource(url: list.url, format: list.format, field: list.field, isAddedByUser: false) {
                let source = Source(
                    id: id, url: list.url, format: list.format, field: list.field, isAddedByUser: false)
                sources.append(source)
                downloads.append(source)
            }
        }
        return downloads
    }

    func refresh(_ registry: Registry) async {
        // A registry in a running refresh may have been edited or removed since that refresh started.
        guard let registry = registries.first(where: { $0.id == registry.id && $0.url == registry.url }) else {
            return
        }
        // The form allows only https, but a hand-edited database could hold any address.
        guard registry.url.scheme == "https" else {
            registryErrors[registry.id] = "The address must start with https://."
            return
        }
        let outcome: Result<HTTPResponse, any Error>
        do {
            outcome = .success(
                try await http.get(registry.url, etag: registry.etag, maxBytes: Self.maxRegistryBytes))
        } catch {
            outcome = .failure(error)
        }
        // The user may have edited or removed the registry during the download.
        guard let index = registries.firstIndex(where: { $0.id == registry.id && $0.url == registry.url }) else {
            return
        }
        switch outcome {
        case .success(let response):
            registryErrors[registry.id] = apply(response, toRegistryAt: index)
        case .failure(let error) where error is HTTPBody.TooLargeError:
            registryErrors[registry.id] = "The registry is larger than \(Self.maxRegistryBytes / 1_000_000) MB."
        case .failure(let error):
            registryErrors[registry.id] = "Couldn't download the registry: \(error.localizedDescription)"
        }
    }

    /// Stores what the registry host answered, and returns why the registry was not updated, or nil.
    ///
    /// The user's switches carry over to the lists with the same ID.
    private func apply(_ response: HTTPResponse, toRegistryAt index: Int) -> String? {
        switch response.status {
        case 304:
            registries[index].checkedAt = clock.now
            store.markRegistryChecked(id: registries[index].id, at: clock.now)
            return nil
        case 200:
            let file: RegistryFile.Contents
            do {
                file = try RegistryFile.parse(response.body)
            } catch {
                return error.message
            }
            let old = registries[index]
            // An entry this version can't read keeps its stored version, so a typo or a newer format in the registry
            // removes no list.
            let kept = old.lists.filter { list in
                file.unreadable.contains(list.id) && !file.lists.contains { $0.id == list.id }
            }
            registries[index].name = file.name
            registries[index].lists = (file.lists + kept).map { list in
                var list = list
                list.isEnabledByUser = old.lists.first { $0.id == list.id }?.isEnabledByUser
                return list
            }
            // Without an ETag the next refresh reads the whole file again, so a newer app reads the entries this one
            // can't.
            registries[index].etag = file.unreadable.isEmpty ? response.etag : nil
            registries[index].checkedAt = clock.now
            store.save(registries[index])
            return nil
        default:
            return Self.problem(status: response.status)
        }
    }

    private static func problem(status: Int?) -> String {
        status.map { "The server answered \($0)." } ?? "The server did not answer over HTTP."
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
            errors[source.id] = "The list is larger than \(Self.maxBytes / 1_000_000) MB."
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
            if start.hasPrefix("<!doctype") || start.hasPrefix("<html") {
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
            guard list.names.count <= Self.maxEntries else {
                return "The list has more than \(Self.maxEntries.formatted()) names."
            }
            let names = Set(list.names)
            guard !names.isEmpty else { return "The list is empty." }
            // A list that lost more than half its names is more likely broken than cleaned up.
            guard acceptsFewer || names.count * 2 >= old.names.count else {
                return "The list lost more than half its names, so the app kept the old ones. "
                    + (old.isAddedByUser
                        ? "To use the smaller list, choose Edit… and click Save."
                        : "To use the smaller list, turn it off and on again.")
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
            return Self.problem(status: response.status)
        }
    }
}
