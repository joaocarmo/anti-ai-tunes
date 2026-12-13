import Foundation
import Testing

@testable import AntiAITunesCore

struct NowPlayingTests {
    let song = Track(name: "Chop Suey!", artist: "System Of A Down", album: "Toxicity")
    let other = Track(name: "Dust on the Wind", artist: "The Velvet Sundown", album: "Floating on Echoes")

    @Test func startsWaiting() {
        #expect(MenuState(nowPlaying: .waiting).lines == ["Waiting for the next song"])
    }

    @Test func reportsANewSongOnce() {
        var now = NowPlaying.waiting
        let first = now.apply(.track(song, .playing))
        let repeated = now.apply(.track(song, .playing))
        let next = now.apply(.track(other, nil))
        #expect(first)
        #expect(!repeated)
        #expect(next)
        #expect(now == .track(other, .playing))
    }

    @Test func pausesAndResumesTheCurrentSong() {
        var now = NowPlaying.track(song, .playing)
        let changed = now.apply(.state(.paused))
        #expect(!changed)
        #expect(now == .track(song, .paused))
        #expect(MenuState(nowPlaying: now).lines == ["Chop Suey!", "System Of A Down", "Paused"])
        now.apply(.state(.playing))
        #expect(MenuState(nowPlaying: now).lines == ["Chop Suey!", "System Of A Down"])
    }

    @Test func stopsOnAStoppedStateOrSong() {
        var now = NowPlaying.track(song, .playing)
        now.apply(.state(.stopped))
        #expect(now == .notPlaying)
        #expect(MenuState(nowPlaying: now).lines == ["Not playing"])
        let changed = now.apply(.track(other, .stopped))
        #expect(!changed)
        #expect(now == .notPlaying)
    }

    @Test func ignoresAStateWhileWaiting() {
        var now = NowPlaying.waiting
        now.apply(.state(.playing))
        #expect(now == .waiting)
    }

    @Test func leavesOutAnEmptyArtist() {
        let stream = Track(name: "Live stream", artist: "", album: "")
        #expect(MenuState(nowPlaying: .track(stream, .playing)).lines == ["Live stream"])
    }
}

struct MenuStateTests {
    @Test func showsTheStatusOfAllLists() throws {
        #expect(MenuState(nowPlaying: .waiting).listDetails == ["0 artists from 0 lists"])
        let url = try #require(URL(string: "https://example.com/ai.txt"))
        let older = Date(timeIntervalSince1970: 0)
        var first = Source(id: 1, url: url, format: .lines, csvColumn: nil, names: ["atomship"], checkedAt: older)
        let second = Source(
            id: 2, url: url, format: .lines, csvColumn: nil, names: ["atomship", "smokey september"],
            checkedAt: older.addingTimeInterval(60))
        let checked = "Checked \(older.formatted(date: .abbreviated, time: .shortened))"
        #expect(
            MenuState(nowPlaying: .waiting, sources: [first, second]).listDetails == [
                "2 artists from 2 lists", checked,
            ])
        first.checkedAt = nil
        #expect(
            MenuState(nowPlaying: .waiting, sources: [first, second]).listDetails[1]
                == "Checked \(older.addingTimeInterval(60).formatted(date: .abbreviated, time: .shortened))")
        #expect(
            MenuState(nowPlaying: .waiting, sources: [first], listsFailed: true).listDetails == [
                "1 artist from 1 list", "Not checked yet", "Some lists failed. See Settings.",
            ])
    }

    @Test func offersNotAIAndWarnsWhenNotSaving() {
        let ai = Track(name: "Dust on the Wind", artist: "The Velvet Sundown", album: "Floating on Echoes")
        let skip = Skip(key: ai.key, parts: ["the velvet sundown"], labels: ["The Velvet Sundown"])
        let menu = MenuState(nowPlaying: .waiting, undoable: skip, failure: "disk I/O error")
        #expect(menu.notAI == "Not AI: The Velvet Sundown")
        #expect(menu.warning == "Changes are not saved: disk I/O error")
        #expect(MenuState(nowPlaying: .waiting).notAI == nil)
    }

    @Test func offersMarkAsAIForAnArtistNotYetMarked() {
        let song = Track(name: "Example Song", artist: "Example Artist", album: "Example Album")
        func label(_ now: NowPlaying, undoable: Skip? = nil, decisions: [Decision] = []) -> String? {
            MenuState(nowPlaying: now, undoable: undoable, decisions: decisions).markAI
        }
        #expect(label(.track(song, .playing)) == "Mark as AI: Example Artist")
        #expect(label(.track(song, .paused)) == "Mark as AI: Example Artist")
        #expect(label(.waiting) == nil)
        #expect(label(.track(Track(name: "Live stream", artist: " ", album: ""), .playing)) == nil)
        let skip = Skip(key: song.key, parts: ["example artist"], labels: ["Example Artist"])
        #expect(label(.track(song, .playing), undoable: skip) == nil)
        func decision(isAI: Bool) -> Decision {
            Decision(name: "example artist", label: nil, isAI: isAI, decidedAt: .now)
        }
        #expect(label(.track(song, .playing), decisions: [decision(isAI: true)]) == nil)
        #expect(label(.track(song, .playing), decisions: [decision(isAI: false)]) == "Mark as AI: Example Artist")
    }

    @Test func offersToFixNotificationsThatCanGoUnseen() {
        func warning(_ access: NotificationAccess?) -> String? {
            MenuState(nowPlaying: .waiting, notifications: access).notificationButton
        }
        #expect(warning(nil) == nil)
        #expect(warning(NotificationAccess(allowed: true, persistent: true)) == nil)
        #expect(warning(NotificationAccess(allowed: false, persistent: true)) == "Turn On Notifications…")
        #expect(warning(NotificationAccess(allowed: true, persistent: false)) == "Show Notifications as Alerts…")
        let menu = MenuState(nowPlaying: .waiting, bundleID: "io.github.joaocarmo.AntiAITunes")
        #expect(
            menu.notificationSettings.absoluteString
                == "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=io.github.joaocarmo.AntiAITunes"
        )
    }
}
