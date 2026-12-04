import Foundation
import Testing

@testable import AntiAITunesCore

@MainActor
struct AppSettingsTests {
    let log = EventLog()
    let defaults = MemoryStorage()

    @Test func startsWithTheDefaultsAndKeepsChanges() {
        let settings = temporarySettings(defaults)
        #expect(settings.notificationCap == 3)
        #expect(settings.notificationCapLabel == "3")
        #expect(settings.dislikesRatedSongs)
        settings.notificationCap = 0
        settings.dislikesRatedSongs = false
        let reopened = temporarySettings(defaults)
        #expect(reopened.notificationCap == 0)
        #expect(reopened.notificationCapLabel == "No limit")
        #expect(reopened.dislikesRatedSongs == false)
    }

    @Test func keepsASavedCapInRange() {
        defaults.set(50, forKey: "notificationCap")
        #expect(temporarySettings(defaults).notificationCap == 10)
        defaults.set(-1, forKey: "notificationCap")
        #expect(temporarySettings(defaults).notificationCap == 0)
    }

    @Test func registersTheLoginItemOnTheFirstLaunchOnly() {
        let item = FakeLoginItem(log: log)
        let settings = temporarySettings(defaults, loginItem: item)
        #expect(settings.launchAtLogin == false)
        settings.registerOnFirstLaunch()
        #expect(settings.launchAtLogin)
        settings.setLaunchAtLogin(false)
        #expect(settings.launchAtLogin == false)
        temporarySettings(defaults, loginItem: item).registerOnFirstLaunch()
        #expect(log.events == ["register", "unregister"])
    }

    @Test func registersAgainAfterAFailureUntilTheUserChooses() {
        let item = FakeLoginItem(log: log)
        item.registerThrows = true
        temporarySettings(defaults, loginItem: item).registerOnFirstLaunch()
        let settings = temporarySettings(defaults, loginItem: item)
        settings.registerOnFirstLaunch()
        #expect(settings.launchAtLogin == false)
        settings.setLaunchAtLogin(false)
        temporarySettings(defaults, loginItem: item).registerOnFirstLaunch()
        #expect(log.events == ["register", "register", "unregister"])
    }

    @Test func asksForApprovalWhenTheSystemWaitsForIt() {
        let item = FakeLoginItem(log: log)
        item.needsApproval = true
        let settings = temporarySettings(defaults, loginItem: item)
        #expect(settings.launchAtLoginNote == "Allow Anti-AI Tunes in System Settings › General › Login Items.")
        item.needsApproval = false
        settings.refreshLaunchAtLogin()
        #expect(settings.launchAtLoginNote == nil)
    }

    @Test func showsWhatTheSystemReports() {
        let item = FakeLoginItem(log: log)
        item.registerEnables = false
        let settings = temporarySettings(defaults, loginItem: item)
        settings.setLaunchAtLogin(true)
        #expect(settings.launchAtLogin == false)
        item.isEnabled = true
        settings.refreshLaunchAtLogin()
        #expect(settings.launchAtLogin)
    }
}
