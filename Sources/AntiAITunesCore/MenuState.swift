import Foundation

/// The text the menu shows.
///
/// Views only render it.
public struct MenuState: Equatable, Sendable {
    /// The song lines: name, artist and playback state.
    public let lines: [String]
    /// The AI List lines: the number of artists and lists, the oldest check and whether any list failed.
    public let listDetails: [String]
    /// The label of the **Not AI** item, or nil when there is nothing to undo.
    public let notAI: String?
    /// The label of the **Mark as AI** item, or nil when the current song has no artist to mark.
    public let markAI: String?
    /// Why changes are not saved, or nil.
    public let warning: String?
    /// The label of the button that opens Notification settings, or nil while notifications show as alerts.
    public let notificationButton: String?
    /// The app's page in Notification settings.
    public let notificationSettings: URL

    /// Creates the menu text for `nowPlaying`, the lists, what **Not AI** undoes, the user's decisions, a store failure
    /// and the notification access.
    ///
    /// **Mark as AI** is left out for the song that **Not AI** applies to, and for an artist already marked.
    ///
    /// `listsFailed` says whether any list failed its last refresh.
    ///
    /// `bundleID` is the app's bundle identifier, for the Notification settings page.
    public init(
        nowPlaying: NowPlaying, sources: [Source] = [], listsFailed: Bool = false, undoable: Skip? = nil,
        decisions: [Decision] = [], failure: String? = nil,
        notifications: NotificationAccess? = nil, bundleID: String? = nil
    ) {
        notAI = undoable.map { "Not AI: \($0.artists)" }
        markAI = nowPlaying.currentTrack.flatMap { track in
            let name = Normalizer.normalize(track.artist)
            let marked = decisions.contains { $0.isAI && $0.name == name }
            return name.isEmpty || marked || track.key == undoable?.key ? nil : "Mark as AI: \(track.artist)"
        }
        warning = failure.map { "Changes are not saved: \($0)" }
        notificationButton =
            switch notifications {
            case .some(let access) where !access.allowed: "Turn On Notifications…"
            case .some(let access) where !access.persistent: "Show Notifications as Alerts…"
            default: nil
            }
        notificationSettings = URL(
            string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(bundleID ?? "")")!
        let artists = sources.reduce(into: Set<String>()) { $0.formUnion($1.names) }.count
        let checkDates = sources.compactMap(\.checkedAt)
        // The oldest check, because the menu stands for all lists. "Some lists failed" covers lists never checked.
        let checked =
            checkDates.min().map { ["Checked \(Self.text($0))"] } ?? (sources.isEmpty ? [] : ["Not checked yet"])
        listDetails =
            ["\(Self.count(artists, "artist")) from \(Self.count(sources.count, "list"))"]
            + checked + (listsFailed ? ["Some lists failed. See Settings."] : [])
        switch nowPlaying {
        case .waiting:
            lines = ["Waiting for the next song"]
        case .notPlaying:
            lines = ["Not playing"]
        case .track(let track, let state):
            let status = state == .paused ? ["Paused"] : []
            lines = [track.name, track.artist].filter { !$0.isEmpty } + status
        }
    }

    /// The count and the word, with the word in the plural unless the count is 1.
    static func count(_ number: Int, _ word: String) -> String {
        "\(number.formatted()) \(word)\(number == 1 ? "" : "s")"
    }

    static func text(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }
}

/// What the user allows for the app's notifications.
public struct NotificationAccess: Equatable, Sendable {
    /// Whether the app may show notifications.
    let allowed: Bool
    /// Whether they stay on screen until the user acts.
    let persistent: Bool

    /// Creates the access from the system's notification settings.
    public init(allowed: Bool, persistent: Bool) {
        self.allowed = allowed
        self.persistent = persistent
    }
}
