import Foundation

/// How a registry's list finds its names.
public enum ListTier: String, CaseIterable, Decodable, Sendable {
    /// People review the names.
    case curated
    /// Rules pick the names, so more real artists match.
    case heuristic
}

/// A list that a registry names.
///
/// The registry owns everything but the user's switch.
public struct RegistryList: Equatable, Identifiable, Sendable {
    /// The list's ID, unique within its registry.
    public let id: String
    let name: String
    let url: URL
    let format: SourceFormat
    /// The CSV column or the JSON path that holds the names, or nil for the `lines` format.
    let field: String?
    let license: String
    let attribution: String
    let homepage: URL
    let tier: ListTier
    /// The IDs of lists in the same registry whose names this list already holds.
    let includes: [String]
    let isEnabledByDefault: Bool
    /// The user's choice, or nil while the list follows the registry.
    var isEnabledByUser: Bool?

    /// Whether the app uses the list.
    var isOn: Bool { isEnabledByUser ?? isEnabledByDefault }
}

/// A registry the user subscribes to: a file that names lists.
public struct Registry: Equatable, Identifiable, Sendable {
    /// The registry's row ID.
    public let id: Int64
    var url: URL
    /// The name in the registry file, or nil before the first download.
    var name: String?
    var etag: String?
    /// When the registry host last answered, or nil before the first download.
    var checkedAt: Date?
    /// The lists, in the registry's order.
    var lists: [RegistryList] = []
}

/// The registry file: `{"version": 1, "name": …, "lists": […]}`, where `name` is optional.
enum RegistryFile {
    /// The newest file version the app reads.
    static let version = 1

    /// Why a registry file can't be used.
    struct Problem: Error, Equatable {
        let message: String
    }

    /// What a registry file holds.
    struct Contents {
        /// The registry's name, or nil.
        let name: String?
        /// The valid lists.
        let lists: [RegistryList]
        /// The IDs of the entries the app can't read.
        let unreadable: Set<String>
    }

    /// Returns what the registry file in `data` holds.
    ///
    /// An invalid entry is skipped, so 1 bad entry never fails the registry. Of 2 entries with the same ID or
    /// address, the first counts.
    static func parse(_ data: Data) throws(Problem) -> Contents {
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data) else {
            throw Problem(message: "The file isn't a valid registry.")
        }
        guard header.version <= version else {
            throw Problem(message: "This registry needs a newer version of Anti-AI Tunes.")
        }
        guard let file = try? decoder.decode(File.self, from: data) else {
            throw Problem(message: "The file isn't a valid registry.")
        }
        var lists: [RegistryList] = []
        for list in file.lists.compactMap(\.list)
        where !lists.contains(where: { $0.id == list.id || $0.url == list.url }) {
            lists.append(list)
        }
        guard !lists.isEmpty else { throw Problem(message: "The registry has no valid lists.") }
        let unreadable = file.lists.filter { $0.list == nil }.compactMap(\.id)
        return Contents(name: file.name.flatMap(nonBlank), lists: lists, unreadable: Set(unreadable))
    }

    private struct Header: Decodable {
        let version: Int
    }

    private struct File: Decodable {
        let name: String?
        let lists: [Entry]
    }

    /// An entry as the file has it.
    ///
    /// Decoding never fails, so 1 bad entry keeps the others.
    private struct Entry: Decodable {
        let list: RegistryList?
        /// The entry's ID, or nil when it has none.
        let id: String?

        init(from decoder: any Decoder) {
            list = (try? Fields(from: decoder)).flatMap(\.list)
            id = (try? ID(from: decoder)).flatMap { nonBlank($0.id) }
        }
    }

    private struct ID: Decodable {
        let id: String
    }

    private struct Fields: Decodable {
        let id, name, url: String
        let format: SourceFormat
        let field: String?
        let license, attribution, homepage: String
        let tier: ListTier
        let includes: [String]?
        let isEnabledByDefault: Bool

        /// The list, or nil when a value is blank or invalid.
        var list: RegistryList? {
            let field = format == .lines ? nil : field?.trimmingCharacters(in: .whitespaces)
            let validField =
                switch format {
                case .csv: field?.isEmpty == false
                case .lines: true
                case .json: field.flatMap(JSONNames.segments) != nil
                }
            guard validField, let id = nonBlank(id), let name = nonBlank(name), let url = URL.httpsAddress(url),
                let license = nonBlank(license), let attribution = nonBlank(attribution),
                let homepage = URL.httpsAddress(homepage)
            else { return nil }
            return RegistryList(
                id: id, name: name, url: url, format: format, field: field, license: license,
                attribution: attribution, homepage: homepage, tier: tier, includes: includes ?? [],
                isEnabledByDefault: isEnabledByDefault)
        }
    }

    private static func nonBlank(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

/// What the registry sheet edits.
public struct RegistryForm: Equatable, Identifiable, Sendable {
    /// The registry being edited, or nil for a new one.
    public let id: Int64?
    /// The address as the user typed it.
    public var url = ""

    /// A form for a new registry.
    public init() { id = nil }

    init(_ registry: Registry) {
        id = registry.id
        url = registry.url.absoluteString
    }

    /// The sheet title.
    public var title: String { id == nil ? "Add Registry" : "Edit Registry" }
}

extension URL {
    /// The `https` URL with a host in `text`, or nil.
    ///
    /// The scheme and host are lowercased, so the same address in other capitals counts as a duplicate.
    static func httpsAddress(_ text: String) -> URL? {
        guard var parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
            parts.scheme?.lowercased() == "https", parts.host?.isEmpty == false
        else { return nil }
        parts.scheme = "https"
        parts.host = parts.host?.lowercased()
        return parts.url
    }
}
