/// A song the app skipped, with what **Not AI** needs to undo it.
public struct Skip: Equatable, Sendable {
    /// The notification category of skip notifications.
    public static let category = "skip"
    /// The identifier of the **Not AI** notification action.
    public static let notAIAction = "notAI"

    let key: String
    let parts: [String]
    let artists: String
    /// Whether the app's dislike stands, from this skip or an earlier one, so **Not AI** must clear it.
    var disliked = false
    /// Whether the song was a favorite before the app's dislike, so **Not AI** must favorite it again.
    var favorited = false

    /// The notification payload that `init?(action:userInfo:)` reads back.
    public var userInfo: [AnyHashable: Any] {
        ["key": key, "parts": parts, "artists": artists, "disliked": disliked, "favorited": favorited]
    }
}

extension Skip {
    /// Creates a skip from a notification response.
    ///
    /// Returns nil unless the response is the **Not AI** action with a skip payload. A payload without `disliked` or
    /// `favorited` parses as false.
    public init?(action: String, userInfo: [AnyHashable: Any]) {
        guard action == Self.notAIAction, let key = userInfo["key"] as? String,
            let parts = userInfo["parts"] as? [String], let artists = userInfo["artists"] as? String
        else { return nil }
        self.init(
            key: key, parts: parts, artists: artists, disliked: userInfo["disliked"] as? Bool ?? false,
            favorited: userInfo["favorited"] as? Bool ?? false)
    }
}

/// The result of an attempt to dislike a song.
public enum Dislike: String, Sendable {
    /// The read-back says the song is disliked.
    case accepted
    /// The read-back says the song is not disliked: Music ignored it.
    case ignored
    /// The attempt or the read-back failed.
    case failed

    /// Creates the result from the read-back text, where anything but "true" or "false" is a failure.
    init(readBack: String?) {
        switch readBack {
        case "true": self = .accepted
        case "false": self = .ignored
        default: self = .failed
        }
    }
}

/// What the user set on a song in the Music app.
///
/// The raw values are the ones the `play` table stores.
enum Rating: String, Equatable {
    case unrated, favorited, disliked

    /// Reads the name, artist, album, `favorited` and `disliked` fields of `track`.
    ///
    /// Returns nil when the read failed or describes another song. A song marked as both counts as disliked.
    init?(fields: [String]?, of track: Track) {
        guard let fields, fields.count == 5,
            Track(name: fields[0], artist: fields[1], album: fields[2]).key == track.key
        else { return nil }
        self = fields[4] == "true" ? .disliked : fields[3] == "true" ? .favorited : .unrated
    }
}
