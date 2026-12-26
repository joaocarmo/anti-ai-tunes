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

    @Test func putsNoLimitAfterTheHighestCap() {
        let settings = temporarySettings(defaults)
        #expect(AppSettings.notificationCapPositions == 1...11)
        for (position, cap) in [(1, 1), (10, 10), (11, 0)] {
            settings.notificationCapPosition = position
            #expect(settings.notificationCap == cap)
            #expect(settings.notificationCapPosition == position)
        }
    }

    @Test func savesTheActionAndTheDelay() {
        let settings = temporarySettings(defaults)
        #expect(settings.matchAction == .skip)
        #expect(settings.actionDelay == 0)
        #expect(settings.actionDelayLabel == "No delay")
        settings.matchAction = .pause
        settings.actionDelay = 10
        let reopened = temporarySettings(defaults)
        #expect(reopened.matchAction == .pause)
        #expect(reopened.actionDelay == 10)
        #expect(reopened.actionDelayLabel == "10 seconds")
    }

    @Test func dislikesOnlyWhenTheActionIsSkip() {
        let settings = temporarySettings(defaults)
        for (action, applies) in [(MatchAction.skip, true), (.pause, false), (.nothing, false)] {
            settings.matchAction = action
            #expect(settings.dislikesApply == applies)
            #expect(settings.dislikesRatedSongs)
        }
    }

    @Test func remembersTheSettingsPane() {
        defaults.set("advanced", forKey: "settingsPane")
        let settings = temporarySettings(defaults)
        #expect(settings.settingsPane == .general)
        settings.settingsPane = .lists
        #expect(temporarySettings(defaults).settingsPane == .lists)
    }

    @Test func readsAnUnknownActionAsSkip() {
        defaults.set("mute", forKey: "matchAction")
        #expect(temporarySettings(defaults).matchAction == .skip)
    }

    @Test func keepsASavedDelayInRangeAndOnAStep() {
        for (saved, read) in [(-5, 0), (2, 0), (3, 5), (7, 5), (8, 10), (58, 60), (90, 60)] {
            defaults.set(saved, forKey: "actionDelay")
            #expect(temporarySettings(defaults).actionDelay == read)
        }
    }

    @Test func setsLaunchAtLoginOnlyWhenAsked() {
        let item = FakeLoginItem(log: log)
        let settings = temporarySettings(defaults, loginItem: item)
        #expect(settings.launchAtLogin == false)
        #expect(log.events.isEmpty)
        settings.setLaunchAtLogin(true)
        #expect(settings.launchAtLogin)
        settings.setLaunchAtLogin(false)
        #expect(settings.launchAtLogin == false)
        item.registerThrows = true
        settings.setLaunchAtLogin(true)
        #expect(settings.launchAtLogin == false)
        #expect(settings.launchAtLoginNote?.hasPrefix("Couldn't change the login item: ") == true)
        #expect(log.events == ["register", "unregister", "register"])
    }

    @Test func asksForApprovalWhenTheSystemWaitsForIt() {
        let item = FakeLoginItem(log: log)
        item.needsApproval = true
        let settings = temporarySettings(defaults, loginItem: item)
        #expect(
            settings.launchAtLoginNote == "Allow Anti-AI Tunes in System Settings › General › Login Items & Extensions."
        )
        item.registerThrows = true
        settings.setLaunchAtLogin(true)
        #expect(
            settings.launchAtLoginNote == "Allow Anti-AI Tunes in System Settings › General › Login Items & Extensions."
        )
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
