import AntiAITunesCore
import AppKit
import Carbon

/// Sends Apple Events to the Music app.
@MainActor
struct MusicControllerAdapter: MusicControlling {
    var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty
    }

    func currentTrackFields() -> [String]? {
        Self.strings(Self.snapshotScript?.executeAndReturnError(nil))
    }

    func currentTrackRating() -> [String]? {
        Self.strings(Self.ratingScript?.executeAndReturnError(nil))
    }

    func nextTrack() {
        _ = Self.nextTrackScript?.executeAndReturnError(nil)
    }

    func previousTrack() {
        _ = Self.previousTrackScript?.executeAndReturnError(nil)
    }

    func dislikeCurrentTrack(name: String, artist: String, album: String) -> String? {
        Self.call("dislike", [name, artist, album])
    }

    func clearDislike(name: String, artist: String, album: String) {
        _ = Self.call("clearDislike", [name, artist, album])
    }

    func favoriteCurrentTrack(name: String, artist: String, album: String) {
        _ = Self.call("favorite", [name, artist, album])
    }

    /// Calls a handler of `trackScript` with arguments as descriptors, never as script text, and returns the result.
    private static func call(_ handler: String, _ strings: [String]) -> String? {
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kASAppleScriptSuite), eventID: AEEventID(kASSubroutineEvent),
            targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
        event.setDescriptor(NSAppleEventDescriptor(string: handler), forKeyword: AEKeyword(keyASSubroutineName))
        let arguments = NSAppleEventDescriptor.list()
        for (index, value) in strings.enumerated() {
            arguments.insert(NSAppleEventDescriptor(string: value), at: index + 1)
        }
        event.setDescriptor(arguments, forKeyword: AEKeyword(keyDirectObject))
        return trackScript?.executeAppleEvent(event, error: nil).stringValue
    }

    private static func strings(_ list: NSAppleEventDescriptor?) -> [String]? {
        list.map { list in
            stride(from: 1, through: list.numberOfItems, by: 1).map { list.atIndex($0)?.stringValue ?? "" }
        }
    }

    // The timeouts keep a busy Music app from blocking the menu for the default 2 minutes.
    private static let nextTrackScript = NSAppleScript(
        source: """
            tell application "Music"
                with timeout of 5 seconds
                    next track
                end timeout
            end tell
            """)

    private static let previousTrackScript = NSAppleScript(
        source: """
            tell application "Music"
                with timeout of 5 seconds
                    previous track
                end timeout
            end tell
            """)

    // 1 command with a 1-second timeout, because the skip waits for the rating and then the dislike. `with timeout`
    // applies to each command. The booleans go out as text, which has a `stringValue`.
    private static let ratingScript = NSAppleScript(
        source: """
            tell application "Music"
                with timeout of 1 second
                    set {theName, theArtist, theAlbum, isFavorite, isDisliked} to ¬
                        (get {name, artist, album, favorited, disliked} of current track)
                end timeout
            end tell
            return {theName, theArtist, theAlbum, isFavorite as text, isDisliked as text}
            """)

    // The song check stops a change from landing on a song that started after the caller read it. `dislike` returns
    // text, which keeps a failed run apart from `false`, and has 1-second timeouts because the skip waits for it.
    private static let trackScript = NSAppleScript(
        source: """
            on isCurrent(trackName, trackArtist, trackAlbum)
                tell application "Music"
                    with timeout of 1 second
                        return (get {name, artist, album} of current track) is {trackName, trackArtist, trackAlbum}
                    end timeout
                end tell
            end isCurrent

            on dislike(trackName, trackArtist, trackAlbum)
                if not isCurrent(trackName, trackArtist, trackAlbum) then return "other song"
                tell application "Music"
                    with timeout of 1 second
                        set disliked of current track to true
                        return (disliked of current track) as text
                    end timeout
                end tell
            end dislike

            on clearDislike(trackName, trackArtist, trackAlbum)
                if not isCurrent(trackName, trackArtist, trackAlbum) then return
                tell application "Music"
                    with timeout of 2 seconds
                        set disliked of current track to false
                    end timeout
                end tell
            end clearDislike

            on favorite(trackName, trackArtist, trackAlbum)
                if not isCurrent(trackName, trackArtist, trackAlbum) then return
                tell application "Music"
                    with timeout of 2 seconds
                        set favorited of current track to true
                    end timeout
                end tell
            end favorite
            """)

    private static let snapshotScript = NSAppleScript(
        source: """
            tell application "Music"
                with timeout of 5 seconds
                    if player state is stopped then return {"stopped", "", "", ""}
                    return {player state as text, name of current track, artist of current track, album of current track}
                end timeout
            end tell
            """)
}
