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
    /// Whether the app opens at login, as the system reports it.
    public private(set) var launchAtLogin = false
    /// What the user must do in System Settings before the app opens at login, or nil.
    public private(set) var launchAtLoginNote: String?

    /// The values the notification cap can take.
    public static let notificationCapRange = 0...10

    @ObservationIgnored private let defaults: any SettingsStorage
    @ObservationIgnored private let loginItem: any LoginItem

    private enum Key {
        static let notificationCap = "notificationCap"
        static let dislikesRatedSongs = "dislikesRatedSongs"
        static let loginItemRegistered = "loginItemRegistered"
    }

    /// Reads the settings from `defaults`, with the defaults for missing values, and the login item's state.
    public init(defaults: any SettingsStorage, loginItem: any LoginItem) {
        self.defaults = defaults
        self.loginItem = loginItem
        let cap = defaults.object(forKey: Key.notificationCap) as? Int ?? 3
        notificationCap = min(max(cap, Self.notificationCapRange.lowerBound), Self.notificationCapRange.upperBound)
        dislikesRatedSongs = defaults.object(forKey: Key.dislikesRatedSongs) as? Bool ?? true
        refreshLaunchAtLogin()
    }

    /// The notification cap as the Settings window shows it.
    public var notificationCapLabel: String {
        notificationCap == 0 ? "No limit" : notificationCap.formatted()
    }

    /// Registers the login item at launch until a registration succeeds or the user sets launch at login, so it
    /// starts on and a later "off" sticks.
    public func registerOnFirstLaunch() {
        guard defaults.object(forKey: Key.loginItemRegistered) as? Bool != true else { return }
        if (try? loginItem.register()) != nil { defaults.set(true, forKey: Key.loginItemRegistered) }
        refreshLaunchAtLogin()
    }

    /// Registers or unregisters the login item, then reads back what the system reports.
    ///
    /// The user's choice ends the registration at launch, even when the call fails.
    public func setLaunchAtLogin(_ on: Bool) {
        defaults.set(true, forKey: Key.loginItemRegistered)
        _ = try? on ? loginItem.register() : loginItem.unregister()
        refreshLaunchAtLogin()
    }

    /// Reads the login item's state again, because the user can change it in System Settings.
    public func refreshLaunchAtLogin() {
        launchAtLogin = loginItem.isEnabled
        launchAtLoginNote =
            loginItem.needsApproval ? "Allow Anti-AI Tunes in System Settings › General › Login Items." : nil
    }
}
