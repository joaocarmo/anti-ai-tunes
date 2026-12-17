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
    /// The `includeRated` of the last dislike.
    var includedRated: Bool?

    init(
        log: EventLog, isRunning: Bool = true, fields: [String]? = nil, readBack: String? = "false",
        onPrevious: @escaping @MainActor () -> Void = {}
    ) {
        self.log = log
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

    func pause() { log.events.append("pause") }

    func play() { log.events.append("play") }

    func previousTrack() {
        log.events.append("previousTrack")
        onPrevious()
    }

    func dislikeCurrentTrack(name: String, artist: String, album: String, includeRated: Bool) -> String? {
        log.events.append("dislike")
        includedRated = includeRated
        return readBack
    }

    func clearDislike() { log.events.append("clearDislike") }
}

@MainActor
struct FakeNotifier: Notifying {
    let log: EventLog
    func post(title: String, body: String, skip: Skip) { log.events.append("post \(title) | \(body)") }
    func post(title: String, body: String) { log.events.append("post \(title) | \(body) | no actions") }
}

/// A time source whose sleeps return at once.
///
/// After `sleepsLeft` sleeps, the next one throws. Each sleep runs `onSleep` first, to simulate what happens during
/// the wait.
@MainActor
final class FakeClock: TimeSource {
    let log: EventLog
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var sleepsLeft = 0
    var onSleep: @MainActor () -> Void = {}

    init(log: EventLog) { self.log = log }

    func sleep(seconds: Double) async throws {
        log.events.append("sleep \(Int(seconds))")
        onSleep()
        guard sleepsLeft > 0 else { throw CancellationError() }
        sleepsLeft -= 1
    }
}

/// The default registry's address, which migration `v6` adds.
let defaultRegistryURL = "https://raw.githubusercontent.com/joaocarmo/anti-ai-tunes/main/lists/registry.json"

/// Answers with `answers` for their addresses, and with `responses` in order for any other address.
///
/// The default registry answers 304 without a log entry once its answers run out, so tests of lists see only list
/// downloads.
@MainActor
final class FakeHTTP: HTTPClient {
    let log: EventLog
    var responses: [Result<HTTPResponse, any Error>]
    /// Answers by address, in order.
    var answers: [String: [Result<HTTPResponse, any Error>]] = [:]

    init(log: EventLog, responses: [Result<HTTPResponse, any Error>]) {
        self.log = log
        self.responses = responses
    }

    /// Runs once, during the next logged download, to simulate what the user does meanwhile.
    var onGet: @MainActor () async -> Void = {}

    func get(_ url: URL, etag: String?, maxBytes: Int) async throws -> HTTPResponse {
        let address = url.absoluteString
        if answers[address]?.isEmpty != false, address == defaultRegistryURL {
            return HTTPResponse(status: 304, etag: etag, body: Data())
        }
        log.events.append("get etag=\(etag ?? "none") max=\(maxBytes)")
        let during = onGet
        onGet = {}
        await during()
        if answers[address]?.isEmpty == false { return try answers[address]!.removeFirst().get() }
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

extension Store {
    /// Records a Not AI decision without a label for each name.
    func allow(_ names: [String], at date: Date) {
        decide(names.map { Decision(name: $0, label: nil, isAI: false, decidedAt: date) })
    }

    /// The names with a Not AI decision.
    func allowed() -> Set<String> { Set(decisions().filter { !$0.isAI }.map(\.name)) }
}

/// A store in a new temporary directory.
@MainActor
func temporaryStore(_ directory: URL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    -> Store
{
    Store(directory: directory)
}
