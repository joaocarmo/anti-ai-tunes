import Foundation
import GRDB
import Testing

@testable import AntiAITunesCore

@MainActor
struct MatchCoordinatorTests {
    let log = EventLog()
    // The Velvet Sundown is on the default AI list. Metadata as Apple Music shows it.
    let ai = Track(name: "Dust on the Wind", artist: "The Velvet Sundown", album: "Floating on Echoes")
    let human = Track(name: "Chop Suey!", artist: "System Of A Down", album: "Toxicity")

    func coordinator(
        listed: Set<String> = ["the velvet sundown"], music: FakeMusic? = nil, store: Store? = nil,
        clock: FakeClock? = nil, settings: AppSettings? = nil
    ) -> MatchCoordinator {
        MatchCoordinator(
            music: music ?? FakeMusic(log: log), notifier: FakeNotifier(log: log), store: store ?? temporaryStore(),
            clock: clock ?? FakeClock(log: log), settings: settings ?? temporarySettings(), listed: { listed })
    }

    @Test func skipsAListedArtistAndNotifies() {
        let match = coordinator()
        match.handle(.track(ai, .playing))
        #expect(log.events == ["dislike", "nextTrack", "post Skipped The Velvet Sundown (AI) | Dust on the Wind"])
        #expect(match.nowPlaying == .track(ai, .playing))
    }

    @Test func leavesOtherArtistsAlone() {
        let match = coordinator()
        match.handle(.track(human, .playing))
        #expect(log.events.isEmpty)
    }

    @Test func checksAPausedSongWhenItPlays() {
        let match = coordinator()
        match.handle(.track(ai, .paused))
        #expect(log.events.isEmpty)
        match.handle(.state(.playing))
        #expect(log.events.first == "dislike")
    }

    @Test func checksEachSongOnceUntilAnotherStarts() {
        let match = coordinator()
        match.handle(.track(ai, .playing))
        match.handle(.track(ai, .playing))
        match.handle(.state(.paused))
        match.handle(.state(.playing))
        #expect(log.events.count == 3)
        match.handle(.track(human, .paused))
        match.handle(.track(ai, .playing))
        #expect(log.events.count == 6)
    }

    @Test func namesAFeaturedArtistFromTheTitle() {
        // A fictional credit: no real song features The Velvet Sundown.
        let match = coordinator(listed: ["grimesai"])
        let song = Track(
            name: "Cold Touch (feat. GrimesAI)", artist: "kito", album: "Cold Touch (feat. GrimesAI) - Single")
        match.handle(.track(song, nil))
        #expect(log.events == ["dislike", "nextTrack", "post Skipped GrimesAI (AI) | Cold Touch (feat. GrimesAI)"])
    }

    @Test func fallsBackToTheNormalizedName() {
        #expect(
            MatchCoordinator.displayName("the velvet sundown", in: "The  Velvet Sundown Dust") == "the velvet sundown")
        #expect(MatchCoordinator.displayName("beyonce", in: "Beyoncé Halo") == "Beyoncé")
    }

    @Test func waitsForTheListAndChecksAgainWhenItArrives() {
        final class List { var names: Set<String> = [] }
        let list = List()
        let match = MatchCoordinator(
            music: FakeMusic(log: log), notifier: FakeNotifier(log: log), store: temporaryStore(),
            clock: FakeClock(log: log), settings: temporarySettings(), listed: { list.names })
        match.handle(.track(ai, .playing))
        #expect(log.events.isEmpty)
        list.names = ["the velvet sundown"]
        match.recheck()
        #expect(log.events.first == "dislike")
    }

    @Test func actsOnlyWhileMusicRuns() {
        let match = coordinator(music: FakeMusic(log: log, isRunning: false))
        match.handle(.track(ai, .playing))
        #expect(log.events.isEmpty)
    }

    @Test func readsTheCurrentSongAtLaunch() {
        coordinator(music: FakeMusic(log: log, isRunning: false)).start()
        #expect(log.events.isEmpty)
        coordinator(music: FakeMusic(log: log, fields: nil)).start()
        #expect(log.events == ["read"])
        let fields = ["playing", ai.name, ai.artist, ai.album]
        let match = coordinator(music: FakeMusic(log: log, fields: fields))
        match.start()
        #expect(match.nowPlaying == .track(ai, .playing))
        #expect(
            log.events == [
                "read", "read", "dislike", "nextTrack", "post Skipped The Velvet Sundown (AI) | Dust on the Wind",
            ])
    }

    // Plays `ai`, which is skipped, then `human`, the song that follows it.
    func skipThenFollow(_ match: MatchCoordinator) throws -> Skip {
        match.handle(.track(ai, .playing))
        match.handle(.track(human, .playing))
        log.events.removeAll()
        return try #require(match.lastSkip)
    }

    @Test func notAIAllowsAndGoesBackTwiceWhenTheFirstCallOnlyRestarts() async throws {
        let clock = FakeClock(log: log)
        clock.sleepsLeft = 1
        let store = temporaryStore()
        let match = coordinator(store: store, clock: clock)
        let skip = try skipThenFollow(match)
        #expect(skip == Skip(key: ai.key, parts: ["the velvet sundown"], labels: ["The Velvet Sundown"]))
        await match.notAI(skip)
        #expect(log.events == ["previousTrack", "sleep 1", "previousTrack"])
        #expect(match.lastSkip == nil)
        #expect(store.allowed() == ["the velvet sundown"])
        match.handle(.track(ai, .playing))
        #expect(log.events.count == 3)
    }

    @Test func notAIStopsWhenTheSkippedSongIsBack() async throws {
        final class Box { var match: MatchCoordinator? }
        let box = Box()
        let clock = FakeClock(log: log)
        clock.sleepsLeft = 1
        let ai = ai
        let music = FakeMusic(log: log, onPrevious: { box.match?.handle(.track(ai, .playing)) })
        let match = coordinator(music: music, clock: clock)
        box.match = match
        let skip = try skipThenFollow(match)
        await match.notAI(skip)
        #expect(log.events == ["previousTrack", "sleep 1"])
    }

    @Test func notAIStopsWhenAnotherSongStartsDuringTheWait() async throws {
        final class Box { var match: MatchCoordinator? }
        let box = Box()
        let clock = FakeClock(log: log)
        clock.sleepsLeft = 1
        let other = Track(name: "Aerials", artist: "System Of A Down", album: "Toxicity")
        let music = FakeMusic(log: log, onPrevious: { box.match?.handle(.track(other, .playing)) })
        let match = coordinator(music: music, clock: clock)
        box.match = match
        let skip = try skipThenFollow(match)
        await match.notAI(skip)
        #expect(log.events == ["previousTrack", "sleep 1"])
    }

    @Test func notAIStopsWhenMusicStopsDuringTheWait() async throws {
        final class Box { var match: MatchCoordinator? }
        let box = Box()
        let clock = FakeClock(log: log)
        clock.sleepsLeft = 1
        let music = FakeMusic(log: log, onPrevious: { box.match?.handle(.state(.stopped)) })
        let match = coordinator(music: music, clock: clock)
        box.match = match
        let skip = try skipThenFollow(match)
        await match.notAI(skip)
        #expect(log.events == ["previousTrack", "sleep 1"])
    }

    @Test func notAIStopsWhenTheWaitIsCancelled() async throws {
        let match = coordinator()
        let skip = try skipThenFollow(match)
        await match.notAI(skip)
        #expect(log.events == ["previousTrack", "sleep 1"])
    }

    @Test func notAIOnlyAllowsAnOlderSkip() async throws {
        let store = temporaryStore()
        let newer = Track(name: "End the Pain", artist: "The Velvet Sundown", album: "Floating on Echoes")
        let match = coordinator(store: store)
        match.handle(.track(ai, .playing))
        let older = try #require(match.lastSkip)
        match.handle(.track(newer, .playing))
        #expect(match.lastSkip == Skip(key: newer.key, parts: ["the velvet sundown"], labels: ["The Velvet Sundown"]))
        log.events.removeAll()
        await match.notAI(older)
        #expect(log.events.isEmpty)
        #expect(store.allowed() == ["the velvet sundown"])
        #expect(match.lastSkip != nil)
    }

    @Test func notAIDoesNotGoBackOnceAnotherSongStarted() async throws {
        let match = coordinator()
        let skip = try skipThenFollow(match)
        match.handle(.track(Track(name: "Aerials", artist: "System Of A Down", album: "Toxicity"), .playing))
        await match.notAI(skip)
        #expect(log.events.isEmpty)
        #expect(match.lastSkip == nil)
    }

    @Test func notAIDoesNotGoBackBeforeTheNextSongStarts() async {
        let match = coordinator()
        match.handle(.track(ai, .playing))
        log.events.removeAll()
        await match.notAI(match.lastSkip!)
        #expect(log.events.isEmpty)
    }

    @Test func notAIDoesNotGoBackWhileMusicIsClosed() async throws {
        let music = FakeMusic(log: log)
        let match = coordinator(music: music)
        let skip = try skipThenFollow(match)
        music.isRunning = false
        await match.notAI(skip)
        #expect(log.events.isEmpty)
    }

    // A clearly fictional artist that the user marks, because a test never lists a real unlisted artist as AI.
    let unlisted = Track(name: "Example Song", artist: "Example Artist", album: "Example Album")
    var markedSkip: String { "post Skipped Example Artist (AI) | Example Song" }

    @Test func marksTheCurrentSongAsAIAndActsOnce() {
        let store = temporaryStore()
        let match = coordinator(listed: [], store: store)
        match.handle(.track(unlisted, .playing))
        #expect(log.events.isEmpty)
        match.markAI(unlisted)
        #expect(log.events == ["dislike", "nextTrack", markedSkip])
        match.recheck()
        #expect(log.events.count == 3)
        #expect(store.decisions().map(\.title) == ["Example Artist"])
        #expect(store.decisions().map(\.trackName) == ["Example Song"])
        #expect(store.decisions().map(\.trackAlbum) == ["Example Album"])
        #expect(match.decisions == store.decisions())
        #expect(match.reportURL(for: "example artist")?.query?.contains("other_reason=") == true)
        #expect(match.reportURL(for: nil) == nil)
    }

    @Test func marksAPausedSongAndActsWhenItPlays() {
        let match = coordinator(listed: [])
        match.handle(.track(unlisted, .paused))
        match.markAI(unlisted)
        #expect(log.events.isEmpty)
        match.handle(.state(.playing))
        #expect(log.events == ["dislike", "nextTrack", markedSkip])
    }

    @Test func onlyMarksASongThatNoLongerPlays() {
        let match = coordinator(listed: [])
        match.handle(.track(ai, .playing))
        match.markAI(unlisted)
        #expect(log.events.isEmpty)
        #expect(match.decisions.map(\.title) == ["Example Artist"])
        match.handle(.track(unlisted, .playing))
        #expect(log.events == ["dislike", "nextTrack", markedSkip])
    }

    @Test func doesNothingWhenMusicAlreadyPlaysAnotherSong() throws {
        let store = temporaryStore()
        let match = coordinator(listed: [], music: FakeMusic(log: log, readBack: "other song"), store: store)
        match.handle(.track(unlisted, .playing))
        match.markAI(unlisted)
        #expect(log.events == ["dislike"])
        #expect(match.lastSkip == nil)
        let action = try #require(store.queue).read { try String?.fetchOne($0, sql: "SELECT action FROM play") }
        #expect(action == .some(nil))
    }

    @Test func marksAfterNotAIAndActsAgainOnTheSamePlay() async throws {
        let match = coordinator(settings: settings(.pause))
        match.handle(.track(ai, .playing))
        match.handle(.state(.paused))
        await match.notAI(try #require(match.lastSkip))
        match.handle(.state(.playing))
        match.markAI(ai)
        #expect(log.events == ["pause", "post Paused The Velvet Sundown (AI) | Dust on the Wind", "play", "pause"])
    }

    @Test func leavesASongWithoutAnArtistUnmarked() {
        let match = coordinator()
        match.markAI(Track(name: "Live stream", artist: " ", album: ""))
        #expect(match.decisions.isEmpty)
    }

    @Test func notAIAfterMarkAsAIAllowsTheArtist() async throws {
        let store = temporaryStore()
        let match = coordinator(listed: [], store: store)
        match.handle(.track(unlisted, .playing))
        match.markAI(unlisted)
        let skip = try #require(match.lastSkip)
        #expect(skip.labels == ["Example Artist"])
        await match.notAI(skip)
        #expect(match.decisions.map(\.isAI) == [false])
        #expect(store.decisions() == match.decisions)
        #expect(store.decisions().map(\.title) == ["Example Artist"])
    }

    @Test func removingANotAIDecisionActsOnTheSongThatPlays() {
        let store = temporaryStore()
        store.allow(["the velvet sundown"], at: .now)
        let match = coordinator(store: store)
        match.handle(.track(ai, .playing))
        #expect(log.events.isEmpty)
        match.removeDecision(nil)
        #expect(match.decisions.count == 1)
        match.removeDecision("the velvet sundown")
        #expect(log.events == ["dislike", "nextTrack", skipped])
        #expect(store.decisions().isEmpty)
    }

    @Test func removingAnAIDecisionCancelsTheActionThatWaits() {
        let match = coordinator(listed: [], clock: clock(), settings: settings(delay: 10))
        match.handle(.track(unlisted, .playing))
        match.markAI(unlisted)
        #expect(match.pending != nil)
        match.removeDecision("example artist")
        #expect(match.pending == nil)
        #expect(match.decisions.isEmpty)
    }

    @Test func startsTheNotificationCapAgainAfterAMark() {
        let clock = FakeClock(log: log)
        let settings = temporarySettings()
        settings.notificationCap = 1
        let match = coordinator(clock: clock, settings: settings)
        func playAI() {
            match.handle(.track(ai, .playing))
            match.handle(.track(human, .playing))
        }
        for _ in 1...2 { playAI() }
        #expect(log.events.filter { $0.hasPrefix("post") }.count == 1)
        clock.now += 60
        match.markAI(ai)
        for _ in 1...2 { playAI() }
        #expect(log.events.filter { $0.hasPrefix("post") }.count == 2)
    }

    @Test func remembersAllowedArtistsAcrossLaunches() {
        let store = temporaryStore()
        store.allow(["the velvet sundown"], at: .now)
        coordinator(store: store).handle(.track(ai, .playing))
        #expect(log.events.isEmpty)
    }

    @Test func recordsEachSongAndWhatTheAppDid() throws {
        let store = temporaryStore()
        let match = coordinator(store: store)
        match.handle(.track(human, .paused))
        match.handle(.state(.playing))
        match.recheck()
        match.handle(.track(ai, .playing))
        let rows = try #require(store.queue).read {
            try String.fetchAll(
                $0,
                sql: """
                    SELECT name || ' | ' || ifnull(action, '-') || ' | ' || ifnull(dislike, '-') || ' | '
                      || (notifiedAt IS NOT NULL)
                    FROM play ORDER BY id
                    """)
        }
        #expect(rows == ["Chop Suey! | - | - | 0", "Dust on the Wind | skip | ignored | 1"])
    }

    @Test func skipsWhenTheDislikeFails() throws {
        let match = coordinator(music: FakeMusic(log: log, readBack: nil))
        match.handle(.track(ai, .playing))
        #expect(log.events == ["dislike", "nextTrack", "post Skipped The Velvet Sundown (AI) | Dust on the Wind"])
        #expect(try #require(match.lastSkip).disliked == false)
    }

    @Test func notAIClearsADislikeThatStuckOnceTheSongIsBack() async throws {
        final class Box { var match: MatchCoordinator? }
        let box = Box()
        let clock = FakeClock(log: log)
        clock.sleepsLeft = 1
        let ai = ai
        let music = FakeMusic(log: log, readBack: "true", onPrevious: { box.match?.handle(.track(ai, .playing)) })
        let match = coordinator(music: music, clock: clock)
        box.match = match
        let skip = try skipThenFollow(match)
        #expect(skip.disliked)
        await match.notAI(skip)
        #expect(log.events == ["previousTrack", "clearDislike", "sleep 1"])
    }

    @Test func notAIDoesNotClearTheDislikeWhileMusicIsClosed() async throws {
        final class Box {
            var match: MatchCoordinator?
            var music: FakeMusic?
        }
        let box = Box()
        let ai = ai
        let music = FakeMusic(
            log: log, readBack: "true",
            onPrevious: {
                box.music?.isRunning = false
                box.match?.handle(.track(ai, .playing))
            })
        let match = coordinator(music: music)
        box.match = match
        box.music = music
        let skip = try skipThenFollow(match)
        await match.notAI(skip)
        #expect(log.events == ["previousTrack", "sleep 1"])
    }

    @Test func notAIClearsTheDislikeOfAnOlderSkipWhenTheSongPlaysAgain() async throws {
        let match = coordinator(music: FakeMusic(log: log, readBack: "true"))
        let skip = try skipThenFollow(match)
        match.handle(.track(Track(name: "Aerials", artist: "System Of A Down", album: "Toxicity"), .playing))
        await match.notAI(skip)
        #expect(log.events.isEmpty)
        match.handle(.track(human, .playing))
        match.handle(.track(ai, .playing))
        match.handle(.track(human, .playing))
        match.handle(.track(ai, .playing))
        #expect(log.events == ["clearDislike"])
    }

    @Test func saysWhenASongHasNoArtist() {
        // Fictional: a stream title without an artist.
        let match = coordinator()
        match.handle(.track(Track(name: "Example Radio Show", artist: " ", album: ""), .playing))
        match.recheck()
        #expect(log.events == ["post Couldn't detect the artist for Example Radio Show |  | no actions"])
    }

    @Test func skipsAFeaturedArtistWhenTheArtistIsMissing() {
        // Fictional: no real song credits GrimesAI only in the title.
        let match = coordinator(listed: ["grimesai"])
        match.handle(.track(Track(name: "Example Song (feat. GrimesAI)", artist: "", album: ""), .playing))
        #expect(log.events == ["dislike", "nextTrack", "post Skipped GrimesAI (AI) | Example Song (feat. GrimesAI)"])
    }

    @Test func capsNotificationsPerSongAndLocalDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        // The clock starts at 17h00min on 15 January 2027 in UTC+9, so local midnight is 7 hours later.
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 9 * 3600))
        let clock = FakeClock(log: log)
        let match = MatchCoordinator(
            music: FakeMusic(log: log), notifier: FakeNotifier(log: log), store: temporaryStore(), clock: clock,
            settings: temporarySettings(), calendar: calendar, listed: { ["the velvet sundown"] })
        func playAI() {
            match.handle(.track(ai, .playing))
            match.handle(.track(human, .playing))
        }
        for _ in 1...4 { playAI() }
        #expect(log.events.filter { $0.hasPrefix("post") }.count == 3)
        #expect(log.events.filter { $0 == "nextTrack" }.count == 4)
        clock.now += 7 * 3600 - 1
        playAI()
        #expect(log.events.filter { $0.hasPrefix("post") }.count == 3)
        clock.now += 1
        playAI()
        #expect(log.events.filter { $0.hasPrefix("post") }.count == 4)
    }

    @Test func followsTheNotificationCapSetting() {
        let settings = temporarySettings()
        let match = coordinator(settings: settings)
        func playAI() {
            match.handle(.track(ai, .playing))
            match.handle(.track(human, .playing))
        }
        settings.notificationCap = 1
        for _ in 1...2 { playAI() }
        #expect(log.events.filter { $0.hasPrefix("post") }.count == 1)
        settings.notificationCap = 0
        for _ in 1...4 { playAI() }
        #expect(log.events.filter { $0.hasPrefix("post") }.count == 5)
    }

    @Test func leavesRatedSongsUndislikedWhenTheSettingIsOff() throws {
        let settings = temporarySettings()
        settings.dislikesRatedSongs = false
        let music = FakeMusic(log: log, readBack: "rated")
        let store = temporaryStore()
        let match = coordinator(music: music, store: store, settings: settings)
        match.handle(.track(ai, .playing))
        #expect(music.includedRated == false)
        #expect(log.events == ["dislike", "nextTrack", "post Skipped The Velvet Sundown (AI) | Dust on the Wind"])
        #expect(try #require(match.lastSkip).disliked == false)
        let dislike = try #require(store.queue).read {
            try String.fetchOne($0, sql: "SELECT action || ' ' || ifnull(dislike, '-') FROM play")
        }
        #expect(dislike == "skip -")
        settings.dislikesRatedSongs = true
        match.handle(.track(human, .playing))
        match.handle(.track(ai, .playing))
        #expect(music.includedRated == true)
    }

    // MARK: Action and delay

    var skipped: String { "post Skipped The Velvet Sundown (AI) | Dust on the Wind" }

    func settings(_ action: MatchAction = .skip, delay: Int = 0) -> AppSettings {
        let settings = temporarySettings()
        settings.matchAction = action
        settings.actionDelay = delay
        return settings
    }

    // A clock whose first sleep runs `during` and returns.
    func clock(during: @escaping @MainActor () -> Void = {}) -> FakeClock {
        let clock = FakeClock(log: log)
        clock.sleepsLeft = 1
        clock.onSleep = {
            clock.onSleep = {}
            during()
        }
        return clock
    }

    @Test func pausesAndRecordsThePause() throws {
        let store = temporaryStore()
        let match = coordinator(store: store, settings: settings(.pause))
        match.handle(.track(ai, .playing))
        #expect(log.events == ["pause", "post Paused The Velvet Sundown (AI) | Dust on the Wind"])
        #expect(match.lastSkip?.action == .pause)
        let row = try #require(store.queue).read {
            try String.fetchOne($0, sql: "SELECT action || ' ' || ifnull(dislike, '-') FROM play")
        }
        #expect(row == "pause -")
    }

    @Test func actsOncePerPlayWhenTheListChanges() throws {
        let store = temporaryStore()
        let match = coordinator(store: store, settings: settings(.pause))
        match.handle(.track(ai, .playing))
        match.handle(.state(.paused))
        match.handle(.state(.playing))
        match.recheck()
        #expect(log.events == ["pause", "post Paused The Velvet Sundown (AI) | Dust on the Wind"])
        match.handle(.state(.stopped))
        match.handle(.track(ai, .playing))
        #expect(log.events.suffix(2) == ["pause", "post Paused The Velvet Sundown (AI) | Dust on the Wind"])
        let other = coordinator(store: store, settings: settings(.nothing))
        other.handle(.track(ai, .playing))
        other.recheck()
        let actions = try #require(store.queue).read {
            try String.fetchAll($0, sql: "SELECT action FROM play WHERE action IS NOT NULL")
        }
        #expect(actions == ["pause", "pause", "nothing"])
    }

    @Test func doesNothingButRecordAndNotify() throws {
        let store = temporaryStore()
        let match = coordinator(store: store, settings: settings(.nothing))
        match.handle(.track(ai, .playing))
        #expect(log.events == ["post Detected The Velvet Sundown (AI) | Dust on the Wind"])
        let row = try #require(store.queue).read { try String.fetchOne($0, sql: "SELECT action FROM play") }
        #expect(row == "nothing")
    }

    @Test func actsAfterTheDelay() async {
        let match = coordinator(clock: clock(), settings: settings(delay: 10))
        match.handle(.track(ai, .playing))
        #expect(log.events.isEmpty)
        #expect(match.undoable == Skip(key: ai.key, parts: ["the velvet sundown"], labels: ["The Velvet Sundown"]))
        await match.pendingTask?.value
        #expect(log.events == ["sleep 10", "dislike", "nextTrack", skipped])
        #expect(match.pending == nil)
        #expect(match.undoable == match.lastSkip)
    }

    @Test func cancelsTheActionWhenTheSongChangesDuringTheDelay() async {
        final class Box { var match: MatchCoordinator? }
        let box = Box()
        let human = human
        let match = coordinator(
            clock: clock { box.match?.handle(.track(human, .playing)) }, settings: settings(delay: 10))
        box.match = match
        match.handle(.track(ai, .playing))
        await match.pendingTask?.value
        #expect(log.events == ["sleep 10"])
        #expect(match.undoable == nil)
    }

    @Test func startsANewDelayWhenTheSongComesBack() async {
        final class Box { var match: MatchCoordinator? }
        let box = Box()
        let (ai, human) = (ai, human)
        let clock = self.clock {
            box.match?.handle(.track(human, .playing))
            box.match?.handle(.track(ai, .playing))
        }
        clock.sleepsLeft = 2
        let match = coordinator(clock: clock, settings: settings(delay: 10))
        box.match = match
        match.handle(.track(ai, .playing))
        let first = match.pendingTask
        await first?.value
        await match.pendingTask?.value
        // The first delay was cancelled, so the app acts once.
        #expect(log.events == ["sleep 10", "sleep 10", "dislike", "nextTrack", skipped])
    }

    @Test func notAICancelsTheActionDuringTheDelay() async throws {
        let store = temporaryStore()
        let match = coordinator(store: store, clock: clock(), settings: settings(delay: 10))
        match.handle(.track(ai, .playing))
        let skip = try #require(match.undoable)
        await match.notAI(skip)
        await match.pendingTask?.value
        #expect(log.events == ["sleep 10"])
        #expect(match.undoable == nil)
        #expect(store.allowed() == ["the velvet sundown"])
    }

    @Test func holdsTheActionWhileTheSongIsPaused() async {
        final class Box { var match: MatchCoordinator? }
        let box = Box()
        let match = coordinator(clock: clock { box.match?.handle(.state(.paused)) }, settings: settings(delay: 10))
        box.match = match
        match.handle(.track(ai, .playing))
        await match.pendingTask?.value
        #expect(log.events == ["sleep 10"])
        match.handle(.state(.playing))
        #expect(log.events == ["sleep 10", "dislike", "nextTrack", skipped])
    }

    @Test func holdsTheActionWhileMusicIsStopped() async {
        final class Box { var match: MatchCoordinator? }
        let box = Box()
        let match = coordinator(clock: clock { box.match?.handle(.state(.stopped)) }, settings: settings(delay: 10))
        box.match = match
        match.handle(.track(ai, .playing))
        await match.pendingTask?.value
        #expect(log.events == ["sleep 10"])
        match.handle(.track(ai, .playing))
        #expect(log.events == ["sleep 10", "dislike", "nextTrack", skipped])
    }

    @Test func notAIFromTheMenuUndoesAnActionWhoseDelayJustEnded() async throws {
        final class Box { var match: MatchCoordinator? }
        let box = Box()
        let clock = clock()
        clock.sleepsLeft = 2
        let ai = ai
        let music = FakeMusic(log: log, readBack: "true", onPrevious: { box.match?.handle(.track(ai, .playing)) })
        let match = coordinator(music: music, clock: clock, settings: settings(delay: 10))
        box.match = match
        match.handle(.track(ai, .playing))
        let menuItem = try #require(match.undoable)
        await match.pendingTask?.value
        match.handle(.track(human, .playing))
        log.events.removeAll()
        await match.notAI(menuItem)
        #expect(log.events == ["previousTrack", "clearDislike", "sleep 1"])
    }

    @Test func keepsTheDelayWhenTheListChangesButStillMatches() async {
        let match = coordinator(clock: clock(), settings: settings(delay: 10))
        match.handle(.track(ai, .playing))
        let first = match.pendingTask
        match.recheck()
        #expect(match.pendingTask == first)
        await match.pendingTask?.value
        #expect(log.events == ["sleep 10", "dislike", "nextTrack", skipped])
    }

    @Test func cancelsTheActionWhenTheListNoLongerMatches() async {
        final class List { var names: Set<String> = ["the velvet sundown"] }
        let list = List()
        let match = MatchCoordinator(
            music: FakeMusic(log: log), notifier: FakeNotifier(log: log), store: temporaryStore(), clock: clock(),
            settings: settings(delay: 10), listed: { list.names })
        match.handle(.track(ai, .playing))
        list.names = ["atomship"]
        match.recheck()
        await match.pendingTask?.value
        #expect(log.events == ["sleep 10"])
        #expect(match.undoable == nil)
    }

    @Test func notAIPlaysAPausedSongAgain() async throws {
        let match = coordinator(settings: settings(.pause))
        match.handle(.track(ai, .playing))
        match.handle(.state(.paused))
        log.events.removeAll()
        let skip = try #require(match.lastSkip)
        await match.notAI(skip)
        #expect(log.events == ["play"])
        #expect(match.lastSkip == nil)
    }

    @Test func notAIDoesNotPlayWhenThePausedSongChanged() async throws {
        let match = coordinator(settings: settings(.pause))
        match.handle(.track(ai, .playing))
        let pause = try #require(match.lastSkip)
        match.handle(.track(human, .paused))
        log.events.removeAll()
        await match.notAI(pause)
        #expect(log.events.isEmpty)
    }

    @Test func notAIOnlyAllowsAfterDoingNothing() async throws {
        let store = temporaryStore()
        let match = coordinator(store: store, settings: settings(.nothing))
        match.handle(.track(ai, .playing))
        log.events.removeAll()
        let skip = try #require(match.lastSkip)
        await match.notAI(skip)
        #expect(log.events.isEmpty)
        #expect(store.allowed() == ["the velvet sundown"])
    }
}
