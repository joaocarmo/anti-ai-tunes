import Foundation
import Observation

/// Where settings are saved: `UserDefaults` in the app.
public protocol SettingsStorage {
    /// Returns the value for `key`, or nil.
    func object(forKey key: String) -> Any?
    /// Saves `value` for `key`.
    func set(_ value: Any?, forKey key: String)
}

extension UserDefaults: SettingsStorage {}

/// A pane of the Settings window.
public enum SettingsPane: String, Sendable {
    case general, lists, artists
}

/// The user's settings, saved in `SettingsStorage`.
@MainActor
@Observable
public final class AppSettings {
    /// The most notifications a song gets on one local day, where 0 means no limit.
    public var notificationCap: Int {
        didSet { defaults.set(notificationCap, forKey: Key.notificationCap) }
    }
    /// Whether the app also dislikes songs the user favorited or disliked.
    public var dislikesRatedSongs: Bool {
        didSet { defaults.set(dislikesRatedSongs, forKey: Key.dislikesRatedSongs) }
    }
    /// What the app does with a song by a listed artist.
    public var matchAction: MatchAction {
        didSet { defaults.set(matchAction.rawValue, forKey: Key.matchAction) }
    }
    /// How many seconds the app waits before it acts on a song.
    public var actionDelay: Int {
        didSet { defaults.set(actionDelay, forKey: Key.actionDelay) }
    }
    /// Whether the app checks GitHub for a newer release.
    public var checksForUpdates: Bool {
        didSet { defaults.set(checksForUpdates, forKey: Key.checksForUpdates) }
    }
    /// The Settings pane, so the window reopens on the last one viewed.
    public var settingsPane: SettingsPane {
        didSet { defaults.set(settingsPane.rawValue, forKey: Key.settingsPane) }
    }
    /// Whether the app opens at login, as the system reports it.
    public private(set) var launchAtLogin = false
    /// What the user must do in System Settings before the app opens at login, or nil.
    public private(set) var launchAtLoginNote: String?

    /// The values the notification cap can take.
    static let notificationCapRange = 0...10
    /// The positions of the cap's stepper: each cap from 1, then no limit.
    public static let notificationCapPositions = 1...notificationCapRange.upperBound + 1
    /// The values the delay can take, in seconds.
    public static let actionDelayRange = 0...60
    /// The step of the delay, in seconds.
    public static let actionDelayStep = 5

    @ObservationIgnored private let defaults: any SettingsStorage
    @ObservationIgnored private let loginItem: any LoginItem

    private enum Key {
        static let notificationCap = "notificationCap"
        static let dislikesRatedSongs = "dislikesRatedSongs"
        static let matchAction = "matchAction"
        static let actionDelay = "actionDelay"
        static let settingsPane = "settingsPane"
        static let checksForUpdates = "checksForUpdates"
    }

    /// Reads the settings from `defaults`, with the defaults for missing values, and the login item's state.
    public init(defaults: any SettingsStorage, loginItem: any LoginItem) {
        self.defaults = defaults
        self.loginItem = loginItem
        let cap = defaults.object(forKey: Key.notificationCap) as? Int ?? 3
        notificationCap = min(max(cap, Self.notificationCapRange.lowerBound), Self.notificationCapRange.upperBound)
        dislikesRatedSongs = defaults.object(forKey: Key.dislikesRatedSongs) as? Bool ?? true
        checksForUpdates = defaults.object(forKey: Key.checksForUpdates) as? Bool ?? true
        let action = defaults.object(forKey: Key.matchAction) as? String
        matchAction = action.flatMap(MatchAction.init(rawValue:)) ?? .skip
        let pane = defaults.object(forKey: Key.settingsPane) as? String
        settingsPane = pane.flatMap(SettingsPane.init(rawValue:)) ?? .general
        let delay = defaults.object(forKey: Key.actionDelay) as? Int ?? 0
        let inRange = min(max(delay, Self.actionDelayRange.lowerBound), Self.actionDelayRange.upperBound)
        // Rounds to the nearest step, so the stepper only shows its own values.
        actionDelay = (inRange + Self.actionDelayStep / 2) / Self.actionDelayStep * Self.actionDelayStep
        refreshLaunchAtLogin()
    }

    /// Whether `dislikesRatedSongs` has an effect: the app dislikes a song only before a skip.
    public var dislikesApply: Bool { matchAction == .skip }

    /// The notification cap as a stepper position, so "No limit" comes after the highest cap.
    public var notificationCapPosition: Int {
        get { notificationCap == 0 ? Self.notificationCapPositions.upperBound : notificationCap }
        set { notificationCap = newValue == Self.notificationCapPositions.upperBound ? 0 : newValue }
    }

    /// The notification cap as the Settings window shows it.
    public var notificationCapLabel: String {
        notificationCap == 0 ? localized("settings.cap.none") : notificationCap.formatted()
    }

    /// The delay as the Settings window shows it.
    public var actionDelayLabel: String {
        // The delay moves in steps of 5, so it never needs the singular.
        actionDelay == 0
            ? localized("settings.delay.none") : localized("settings.delay.seconds", actionDelay.formatted())
    }

    /// Registers or unregisters the login item, then reads back what the system reports.
    ///
    /// Only the user turns launch at login on: the app never registers the login item on its own.
    public func setLaunchAtLogin(_ on: Bool) {
        do {
            try on ? loginItem.register() : loginItem.unregister()
            refreshLaunchAtLogin()
        } catch {
            refreshLaunchAtLogin()
            // The approval note wins, because it tells the user what to do.
            launchAtLoginNote = launchAtLoginNote ?? localized("settings.login.failed", error.localizedDescription)
        }
    }

    /// Reads the login item's state again, because the user can change it in System Settings.
    public func refreshLaunchAtLogin() {
        launchAtLogin = loginItem.isEnabled
        launchAtLoginNote =
            loginItem.needsApproval ? localized("settings.login.approval") : nil
    }
}
