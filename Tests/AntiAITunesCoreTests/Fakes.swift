import Foundation

@testable import AntiAITunesCore

/// One log for every fake, so a test can check the order of calls.
@MainActor
final class EventLog {
    var events: [String] = []
}

@MainActor
final class FakeMusic: MusicControlling {
    let log: EventLog
    var isRunning: Bool
    let fields: [String]?
    /// The read-back after a dislike: false by default, as Music answers for streamed songs on macOS 27.
    let readBack: String?
    /// Runs after each `previousTrack`, to simulate what Music announces next.
    let onPrevious: @MainActor () -> Void
    /// What `currentTrackRating` returns: by default the tests' AI song, unrated, and nil for a failed read.
    var rating: [String]?
    /// The name, artist and album of the last `clearDislike` or `favoriteCurrentTrack`.
    var changedTrack: [String]?
    /// What `clearDislike` and `favoriteCurrentTrack` return: false simulates a failed song check.
    var changeSucceeds = true

    init(
        log: EventLog, isRunning: Bool = true, fields: [String]? = nil, readBack: String? = "false",
        rating: [String]? = unrated(
            Track(name: "Dust on the Wind", artist: "The Velvet Sundown", album: "Floating on Echoes")),
        onPrevious: @escaping @MainActor () -> Void = {}
    ) {
        self.log = log
        self.rating = rating
        self.isRunning = isRunning
        self.fields = fields
        self.readBack = readBack
        self.onPrevious = onPrevious
    }

    func currentTrackFields() -> [String]? {
        log.events.append("read")
        return fields
    }

    func nextTrack() { log.events.append("nextTrack") }

    func previousTrack() {
        log.events.append("previousTrack")
        onPrevious()
    }

    func currentTrackRating() -> [String]? { rating }

    func dislikeCurrentTrack(name: String, artist: String, album: String) -> String? {
        log.events.append("dislike")
        return readBack
    }

    func clearDislike(name: String, artist: String, album: String) -> Bool {
        log.events.append("clearDislike")
        changedTrack = [name, artist, album]
        return changeSucceeds
    }

    func favoriteCurrentTrack(name: String, artist: String, album: String) -> Bool {
        log.events.append("favorite")
        changedTrack = [name, artist, album]
        return changeSucceeds
    }
}

@MainActor
struct FakeNotifier: Notifying {
    let log: EventLog
    func post(title: String, body: String, skip: Skip) { log.events.append("post \(title) | \(body)") }
    func post(title: String, body: String) { log.events.append("post \(title) | \(body) | no actions") }
}

/// A time source whose sleeps return at once.
///
/// After `sleepsLeft` sleeps, the next one throws.
@MainActor
final class FakeClock: TimeSource {
    let log: EventLog
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var sleepsLeft = 0

    init(log: EventLog) { self.log = log }

    func sleep(seconds: Double) async throws {
        log.events.append("sleep \(Int(seconds))")
        guard sleepsLeft > 0 else { throw CancellationError() }
        sleepsLeft -= 1
    }
}

/// Answers with `responses` in order.
@MainActor
final class FakeHTTP: HTTPClient {
    let log: EventLog
    var responses: [Result<HTTPResponse, any Error>]

    init(log: EventLog, responses: [Result<HTTPResponse, any Error>]) {
        self.log = log
        self.responses = responses
    }

    func get(_ url: URL, etag: String?, maxBytes: Int) async throws -> HTTPResponse {
        log.events.append("get etag=\(etag ?? "none") max=\(maxBytes)")
        return try responses.removeFirst().get()
    }
}

@MainActor
final class FakeLoginItem: LoginItem {
    let log: EventLog
    var isEnabled = false
    var needsApproval = false
    /// What `register` sets `isEnabled` to: false simulates a registration that needs approval.
    var registerEnables = true
    /// Whether `register` throws, as `SMAppService` does when the registration fails.
    var registerThrows = false

    init(log: EventLog) { self.log = log }

    func register() throws {
        log.events.append("register")
        if registerThrows { throw CancellationError() }
        isEnabled = registerEnables
    }

    func unregister() {
        log.events.append("unregister")
        isEnabled = false
    }
}

/// The rating fields of `track` when the user has not rated it.
func unrated(_ track: Track) -> [String] {
    [track.name, track.artist, track.album, "false", "false"]
}

/// Settings kept in memory.
final class MemoryStorage: SettingsStorage {
    var values: [String: Any] = [:]
    func object(forKey key: String) -> Any? { values[key] }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
}

/// Settings in new memory storage, with a fake login item.
@MainActor
func temporarySettings(_ defaults: MemoryStorage = MemoryStorage(), loginItem: FakeLoginItem? = nil) -> AppSettings {
    AppSettings(defaults: defaults, loginItem: loginItem ?? FakeLoginItem(log: EventLog()))
}

/// A store in a new temporary directory.
@MainActor
func temporaryStore(_ directory: URL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    -> Store
{
    Store(directory: directory)
}
