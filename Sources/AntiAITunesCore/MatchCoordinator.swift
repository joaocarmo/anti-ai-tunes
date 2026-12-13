import Foundation
import Observation

/// Follows the Music app, records each song, acts on songs by listed artists and undoes an action with **Not AI**.
@MainActor
@Observable
public final class MatchCoordinator {
    /// What the Music app is doing.
    public private(set) var nowPlaying = NowPlaying.waiting
    /// The most recent action that **Not AI** can still undo, or nil.
    public private(set) var lastSkip: Skip?
    /// The match whose action waits for the delay, or nil.
    private(set) var pending: Skip?
    @ObservationIgnored private(set) var pendingTask: Task<Void, Never>?
    // The delay of `pending` has ended, and its action waits for the song to play again.
    @ObservationIgnored private var due = false
    @ObservationIgnored private var checkedKey: String?
    // The song that started after `lastSkip`. Going back is safe only while it plays.
    @ObservationIgnored private var followerKey: String?
    @ObservationIgnored private var allowed: Set<String>
    // The current song's history row, from the first time it plays.
    @ObservationIgnored private var play: Play?
    // Skipped songs whose dislike **Not AI** clears the next time they play.
    @ObservationIgnored private var clearKeys: Set<String> = []
    private let music: any MusicControlling
    private let notifier: any Notifying
    private let store: Store
    private let clock: any TimeSource
    private let settings: AppSettings
    private let listed: @MainActor () -> Set<String>
    private let calendar: Calendar

    /// Creates a coordinator that acts on songs by the artists that `listed` returns, unless `store` allows them.
    ///
    /// `calendar` sets the local day of the notification cap. `settings` sets the action, its delay, the cap and
    /// whether rated songs are disliked.
    public init(
        music: any MusicControlling, notifier: any Notifying, store: Store, clock: any TimeSource,
        settings: AppSettings, calendar: Calendar = .autoupdatingCurrent,
        listed: @escaping @MainActor () -> Set<String>
    ) {
        self.music = music
        self.notifier = notifier
        self.store = store
        self.clock = clock
        self.settings = settings
        self.calendar = calendar
        self.listed = listed
        allowed = store.allowed()
    }

    /// What **Not AI** in the menu applies to: the action that waits for its delay, or else the most recent one.
    public var undoable: Skip? { pending ?? lastSkip }

    /// Reads the current song once at launch, if Music is running.
    public func start() {
        guard music.isRunning, let fields = music.currentTrackFields(), let event = PlayerEvent(snapshot: fields)
        else { return }
        handle(event)
    }

    /// Applies an update from the Music app.
    ///
    /// Checks each song once, the first time it plays. Another song cancels an action that waits. The same song
    /// after a stop keeps it.
    public func handle(_ event: PlayerEvent) {
        if nowPlaying.apply(event) {
            if nowPlaying.currentTrack?.key != pending?.key { cancelPending() }
            checkedKey = nil
            play = nil
            if lastSkip != nil, followerKey == nil { followerKey = nowPlaying.currentTrack?.key }
            if let key = nowPlaying.currentTrack?.key, clearKeys.remove(key) != nil, music.isRunning {
                music.clearDislike()
            }
        }
        check()
        runDue()
    }

    /// Checks the current song again, for example after the list changed.
    public func recheck() {
        checkedKey = nil
        check()
    }

    /// Allows the matched artists and undoes the action.
    ///
    /// An action that waits for its delay is cancelled. Only the most recent action is undone. After a skip, it goes
    /// back only while the song after the skip plays. It sends `previous track`, waits 1 second, and sends it once
    /// more if the song after the skip still plays, because the first call may only restart that song. After a pause,
    /// it plays the song again while it is still paused. If the dislike stuck, it clears it the next time the
    /// skipped song plays, for any skip.
    public func notAI(_ skip: Skip) async {
        allowed.formUnion(skip.parts)
        store.allow(skip.parts, at: clock.now)
        if skip.key == pending?.key { return cancelPending() }
        // Compares keys, because the menu may still hold the match from before its delay ended.
        let latest = skip.key == lastSkip?.key ? lastSkip : nil
        if (latest ?? skip).disliked { clearKeys.insert(skip.key) }
        guard let latest else { return }
        lastSkip = nil
        switch latest.action {
        case .skip:
            await goBack()
        case .pause:
            if case .track(let track, .paused) = nowPlaying, track.key == skip.key, music.isRunning { music.play() }
        case .nothing:
            break
        }
    }

    private func goBack() async {
        guard let follower = followerKey, nowPlaying.currentTrack?.key == follower, music.isRunning else { return }
        music.previousTrack()
        guard (try? await clock.sleep(seconds: 1)) != nil, nowPlaying.currentTrack?.key == follower, music.isRunning
        else { return }
        music.previousTrack()
    }

    private func check() {
        guard case .track(let track, .playing) = nowPlaying else { return }
        if play == nil { play = Play(key: track.key, id: store.addPlay(track, at: clock.now)) }
        let listed = listed()
        // An empty list has not loaded yet. `recheck()` runs when it arrives.
        guard track.key != checkedKey, !listed.isEmpty else { return }
        checkedKey = track.key
        let verdict = Verdict(parts: track.artistParts(), listed: listed, allowed: allowed)
        if !verdict.isMatch, Normalizer.normalize(track.artist).isEmpty, mayNotify() {
            notifier.post(title: "Couldn't detect the artist for \(track.name)", body: "")
        }
        guard verdict.isMatch, music.isRunning else { return cancelPending() }
        // A recheck keeps the action that waits for this song, and does not repeat one that already ran.
        guard pending == nil, play?.acted != true else { return }
        let names = verdict.matched.map { Self.displayName($0, in: track.artist + " " + track.name) }
        let match = Skip(
            key: track.key, parts: verdict.matched, artists: names.joined(separator: ", "),
            action: settings.matchAction)
        let delay = settings.actionDelay
        // Without a delay, this runs in the same main-actor turn as the `playerInfo` that matched, so the key is
        // still the latest.
        guard delay > 0 else { return act(match, track) }
        pending = match
        pendingTask = Task { [clock] in
            // Every path that drops `pending` cancels this task.
            guard (try? await clock.sleep(seconds: Double(delay))) != nil, !Task.isCancelled else { return }
            due = true
            runDue()
        }
    }

    /// Runs the action that waits, once its delay has ended and its song plays.
    private func runDue() {
        guard due, let pending, case .track(let track, .playing) = nowPlaying, track.key == pending.key,
            music.isRunning
        else { return }
        cancelPending()
        act(pending, track)
    }

    private func cancelPending() {
        pendingTask?.cancel()
        pending = nil
        due = false
    }

    private func act(_ match: Skip, _ track: Track) {
        var match = match
        var dislike: Dislike?
        switch match.action {
        case .skip:
            // A dislike after `next track` would land on the next song.
            dislike = Dislike(
                readBack: music.dislikeCurrentTrack(
                    name: track.name, artist: track.artist, album: track.album,
                    includeRated: settings.dislikesRatedSongs))
            music.nextTrack()
            match.disliked = dislike == .accepted
        case .pause:
            music.pause()
        case .nothing:
            break
        }
        store.recordAction(play: play?.id, action: match.action, dislike: dislike)
        play?.acted = true
        lastSkip = match
        followerKey = nil
        if mayNotify() {
            notifier.post(title: "\(match.action.verb) \(match.artists) (AI)", body: track.name, skip: match)
        }
    }

    /// Returns true and records the notification, unless this play already got one or the song reached the daily cap.
    ///
    /// A cap of 0 means no limit.
    private func mayNotify() -> Bool {
        let cap = settings.notificationCap
        guard var play, !play.notified,
            cap == 0 || store.notificationCount(trackKey: play.key, since: calendar.startOfDay(for: clock.now)) < cap
        else { return false }
        play.notified = true
        self.play = play
        store.recordNotification(play: play.id, at: clock.now)
        return true
    }

    /// The matched name as Music shows it, or the normalized name when it cannot be found.
    static func displayName(_ part: String, in text: String) -> String {
        text.range(of: part, options: [.caseInsensitive, .diacriticInsensitive]).map { String(text[$0]) } ?? part
    }
}

/// A song's history row while it plays.
private struct Play {
    let key: String
    let id: Int64?
    var notified = false
    var acted = false
}
