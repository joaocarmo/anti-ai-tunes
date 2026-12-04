import Foundation
import Observation

/// The user's settings, saved in `UserDefaults`.
@MainActor
@Observable
public final class AppSettings {
    /// The most notifications a song gets on one local day, where 0 means no limit.
    public var notificationCap: Int {
        didSet { defaults.set(notificationCap, forKey: Key.notificationCap) }
    }
    /// Whether the app also dislikes songs the user favourited or disliked.
    public var dislikesRatedSongs: Bool {
        didSet { defaults.set(dislikesRatedSongs, forKey: Key.dislikesRatedSongs) }
    }
    /// Whether the app opens at login, as the system reports it.
    public private(set) var launchAtLogin: Bool

    /// The values the notification cap can take.
    public static let notificationCapRange = 0...10

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let loginItem: any LoginItem

    private enum Key {
        static let notificationCap = "notificationCap"
        static let dislikesRatedSongs = "dislikesRatedSongs"
        static let loginItemRegistered = "loginItemRegistered"
    }

    /// Reads the settings from `defaults`, with the defaults for missing values, and the login item's state.
    public init(defaults: UserDefaults, loginItem: any LoginItem) {
        self.defaults = defaults
        self.loginItem = loginItem
        let cap = defaults.object(forKey: Key.notificationCap) as? Int ?? 3
        notificationCap = min(max(cap, Self.notificationCapRange.lowerBound), Self.notificationCapRange.upperBound)
        dislikesRatedSongs = defaults.object(forKey: Key.dislikesRatedSongs) as? Bool ?? true
        launchAtLogin = loginItem.isEnabled
    }

    /// The notification cap as the Settings window shows it.
    public var notificationCapLabel: String {
        notificationCap == 0 ? "No limit" : notificationCap.formatted()
    }

    /// Registers the login item on the first launch only, so launch at login starts on and a later "off" sticks.
    public func registerOnFirstLaunch() {
        guard !defaults.bool(forKey: Key.loginItemRegistered) else { return }
        defaults.set(true, forKey: Key.loginItemRegistered)
        setLaunchAtLogin(true)
    }

    /// Registers or unregisters the login item, then reads back what the system reports.
    public func setLaunchAtLogin(_ on: Bool) {
        if on { loginItem.register() } else { loginItem.unregister() }
        refreshLaunchAtLogin()
    }

    /// Reads the login item's state again, because the user can change it in System Settings.
    public func refreshLaunchAtLogin() {
        launchAtLogin = loginItem.isEnabled
    }
}
