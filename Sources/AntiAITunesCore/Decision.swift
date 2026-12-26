import Foundation

/// The user's choice about 1 artist name: AI, from **Mark as AI**, or Not AI, from **Not AI**.
public struct Decision: Equatable, Identifiable, Sendable {
    /// The normalized name that matching compares.
    let name: String
    /// The name as Music showed it, or nil when it was not recorded.
    let label: String?
    /// Whether the user marked the name as AI.
    let isAI: Bool
    let decidedAt: Date
    /// The song that played when the user chose **Mark as AI**, or nil when none was recorded.
    var trackName: String?
    /// That song's album, as Music showed it.
    var trackAlbum: String?

    /// The normalized name.
    public var id: String { name }
    /// The name the Settings window shows.
    public var title: String { label ?? name }
    /// The verdict and the date.
    public var details: [String] { [localized(isAI ? "decision.ai" : "decision.notAI"), MenuState.text(decidedAt)] }

    /// The CennoxX form that suggests the artist for the community list, or nil for Not AI.
    ///
    /// The form's notes name the song, when one was recorded. The form also asks for Spotify links, which the user
    /// adds.
    public var reportURL: URL? {
        guard isAI else { return nil }
        var parts = URLComponents(string: "https://github.com/CennoxX/spotify-ai-blocker/issues/new")!
        parts.queryItems = [
            URLQueryItem(name: "template", value: "ai-artist.yml"), URLQueryItem(name: "artist_name", value: title),
        ]
        if let trackName {
            var song = "\"\(trackName)\""
            if let trackAlbum, !trackAlbum.isEmpty { song += " from \"\(trackAlbum)\"" }
            // In English, because the upstream maintainers read it.
            parts.queryItems?.append(
                URLQueryItem(name: "other_reason", value: "Marked as AI while \(song) played in Apple Music."))
        }
        // `URLComponents` leaves `+` as is, and the server reads it as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }

    /// The text for an empty list of decisions, or nil when there are decisions.
    public static func placeholder(for decisions: [Decision]) -> String? {
        decisions.isEmpty ? localized("decision.placeholder") : nil
    }
}
