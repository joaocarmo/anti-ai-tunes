import Foundation
import Observation

/// Follows the Music app, records each song, skips songs by listed artists and undoes a skip with **Not AI**.
@MainActor
@Observable
public final class MatchCoordinator {
    /// What the Music app is doing.
    public private(set) var nowPlaying = NowPlaying.waiting
    /// The most recent skip that **Not AI** can still undo, or nil.
    public private(set) var lastSkip: Skip?
    @ObservationIgnored private var checkedKey: String?
    // The song that started after `lastSkip`. Going back is safe only while it plays.
    @ObservationIgnored private var followerKey: String?
    @ObservationIgnored private var allowed: Set<String>
    // The current song's history row, from the first time it plays.
    @ObservationIgnored private var play: Play?
    // Skipped songs whose dislike **Not AI** clears the next time they play, with whether to favorite them again.
    // `Store` keeps them across launches.
    @ObservationIgnored private var clearKeys: [String: Bool]
    private let music: any MusicControlling
    private let notifier: any Notifying
    private let store: Store
    private let clock: any TimeSource
    private let settings: AppSettings
    private let listed: @MainActor () -> Set<String>
    private let calendar: Calendar

    /// Creates a coordinator that skips songs by the artists that `listed` returns, unless `store` allows them.
    ///
    /// `calendar` sets the local day of the notification cap. `settings` sets the cap and whether favorites are
    /// disliked.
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
        clearKeys = store.pendingClears()
    }

    /// Reads the current song once at launch, if Music is running.
    public func start() {
        guard music.isRunning, let fields = music.currentTrackFields(), let event = PlayerEvent(snapshot: fields)
        else { return }
        handle(event)
    }

    /// Applies an update from the Music app.
    ///
    /// Checks each song once, the first time it plays.
    public func handle(_ event: PlayerEvent) {
        if nowPlaying.apply(event) {
            checkedKey = nil
            play = nil
            if lastSkip != nil, followerKey == nil { followerKey = nowPlaying.currentTrack?.key }
            // The entry stays until every change ran, so a failed call is tried again the next time the song plays.
            if let track = nowPlaying.currentTrack, let favorite = clearKeys[track.key], music.isRunning,
                music.clearDislike(name: track.name, artist: track.artist, album: track.album),
                !favorite || music.favoriteCurrentTrack(name: track.name, artist: track.artist, album: track.album)
            {
                clearKeys[track.key] = nil
                store.removePendingClear(trackKey: track.key)
            }
        }
        check()
    }

    /// Checks the current song again, for example after the list changed.
    public func recheck() {
        checkedKey = nil
        check()
    }

    /// Allows the skipped artists and, for the most recent skip, goes back to the skipped song.
    ///
    /// It goes back only while the song after the skip plays. It sends `previous track`, waits 1 second, and sends it
    /// once more if the song after the skip still plays, because the first call may only restart that song. If the
    /// dislike stuck, it clears it the next time the skipped song plays, for any skip and also after a relaunch, and
    /// favorites the song again if it was a favorite.
    public func notAI(_ skip: Skip) async {
        allowed.formUnion(skip.parts)
        store.allow(skip.parts, at: clock.now)
        if skip.disliked {
            clearKeys[skip.key] = skip.favorited
            store.addPendingClear(trackKey: skip.key, favorite: skip.favorited)
        }
        guard skip == lastSkip else { return }
        lastSkip = nil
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
        // This runs in the same main-actor turn as the `playerInfo` that matched, so the key is still the latest.
        // A delay before acting must compare the key again.
        guard verdict.isMatch, music.isRunning else { return }
        let rating = Rating(fields: music.currentTrackRating(), of: track)
        // A disliked song is left alone, so **Not AI** never clears the user's dislike. An unread rating may hide one.
        let dislikes = rating == .unrated || (rating == .favorited && settings.dislikesFavorites)
        // A dislike after `next track` would land on the next song.
        let dislike =
            dislikes
            ? Dislike(readBack: music.dislikeCurrentTrack(name: track.name, artist: track.artist, album: track.album))
            : nil
        music.nextTrack()
        // A dislike the app set on an earlier play still stands, and **Not AI** may clear it.
        let before = rating == .disliked ? store.ratingBeforeDislike(trackKey: track.key) : nil
        store.recordSkip(play: play?.id, dislike: dislike, rating: rating)
        let names = verdict.matched.map { Self.displayName($0, in: track.artist + " " + track.name) }
        let skip = Skip(
            key: track.key, parts: verdict.matched, artists: names.joined(separator: ", "),
            disliked: dislike == .accepted || before != nil,
            favorited: (rating == .favorited && dislike == .accepted) || before == .favorited)
        lastSkip = skip
        followerKey = nil
        if mayNotify() { notifier.post(title: "Skipped \(skip.artists) (AI)", body: track.name, skip: skip) }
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
}
