/// What the app does with a song by a listed artist.
public enum MatchAction: String, CaseIterable, Sendable {
    case skip, pause, nothing

    /// The name the Settings window shows.
    public var label: String {
        switch self {
        case .skip: localized("action.skip")
        case .pause: localized("action.pause")
        case .nothing: localized("action.nothing")
        }
    }

    /// The notification title for a song by `artists`.
    func notificationTitle(_ artists: String) -> String {
        switch self {
        case .skip: localized("notification.skipped", artists)
        case .pause: localized("notification.paused", artists)
        case .nothing: localized("notification.detected", artists)
        }
    }
}

/// A song the app acted on, with what **Not AI** needs to undo it.
public struct Skip: Equatable, Sendable {
    /// The notification category of skip notifications.
    public static let category = "skip"
    /// The identifier of the **Not AI** notification action.
    public static let notAIAction = "notAI"
    /// The title of the **Not AI** notification action.
    public static var notAITitle: String { localized("notification.notAI") }

    let key: String
    let parts: [String]
    /// The matched names as Music shows them, 1 per part.
    let labels: [String]
    /// Whether the dislike before the skip stuck, so **Not AI** must clear it.
    var disliked = false
    /// What the app did with the song.
    var action = MatchAction.skip

    /// The matched names as Music shows them.
    var artists: String { labels.joined(separator: ", ") }

    /// The notification payload that `init?(action:userInfo:)` reads back.
    public var userInfo: [AnyHashable: Any] {
        ["key": key, "parts": parts, "labels": labels, "disliked": disliked, "action": action.rawValue]
    }
}

extension Skip {
    /// Creates a skip from a notification response.
    ///
    /// Returns nil unless the response is the **Not AI** action with a skip payload. A payload without `disliked`
    /// parses as not disliked, and one without `action` as a skip. A payload without `labels` uses its `artists` text
    /// for 1 part, and otherwise the parts.
    public init?(action: String, userInfo: [AnyHashable: Any]) {
        guard action == Self.notAIAction, let key = userInfo["key"] as? String,
            let parts = userInfo["parts"] as? [String]
        else { return nil }
        let labels = userInfo["labels"] as? [String] ?? (userInfo["artists"] as? String).map { [$0] } ?? []
        self.init(
            key: key, parts: parts, labels: labels.count == parts.count ? labels : parts,
            disliked: userInfo["disliked"] as? Bool ?? false,
            action: (userInfo["action"] as? String).flatMap(MatchAction.init(rawValue:)) ?? .skip)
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
    ///
    /// Returns nil for "rated": the song was left alone, so no attempt ran.
    init?(readBack: String?) {
        switch readBack {
        case "true": self = .accepted
        case "false": self = .ignored
        case "rated": return nil
        default: self = .failed
        }
    }
}
