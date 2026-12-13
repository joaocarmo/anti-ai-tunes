import Foundation

/// The text the menu shows.
///
/// Views only render it.
public struct MenuState: Equatable, Sendable {
    /// The song lines: name, artist and playback state.
    public let lines: [String]
    /// The AI list lines: the number of artists, when the list last changed and when the app last checked it.
    public let listDetails: [String]
    /// The label of the **Not AI** item, or nil when there is nothing to undo.
    public let notAI: String?
    /// Why changes are not saved, or nil.
    public let warning: String?
    /// The label of the button that opens Notification settings, or nil while notifications show as alerts.
    public let notificationButton: String?
    /// The app's page in Notification settings.
    public let notificationSettings: URL

    /// Creates the menu text for `nowPlaying`, `list`, what **Not AI** undoes, a store failure and the notification
    /// access.
    ///
    /// `bundleID` is the app's bundle identifier, for the Notification settings page.
    public init(
        nowPlaying: NowPlaying, list: ListCache? = nil, undoable: Skip? = nil, failure: String? = nil,
        notifications: NotificationAccess? = nil, bundleID: String? = nil
    ) {
        notAI = undoable.map { "Not AI: \($0.artists)" }
        warning = failure.map { "Changes are not saved: \($0)" }
        notificationButton =
            switch notifications {
            case .some(let access) where !access.allowed: "Turn On Notifications…"
            case .some(let access) where !access.persistent: "Show Notifications as Alerts…"
            default: nil
            }
        notificationSettings = URL(
            string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(bundleID ?? "")")!
        if let list {
            let changed = list.changedAt.map { ["Changed \(Self.text($0))"] } ?? []
            listDetails =
                ["\(list.names.count.formatted()) artists"] + changed + ["Checked \(Self.text(list.checkedAt))"]
        } else {
            listDetails = ["Not loaded yet"]
        }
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

    private static func text(_ date: Date) -> String {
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
