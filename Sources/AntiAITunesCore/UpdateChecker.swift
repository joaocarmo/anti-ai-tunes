import Foundation
import Observation

/// Checks GitHub for a newer release while the user allows it, and offers it in the menu.
@MainActor
@Observable
public final class UpdateChecker {
    /// The repository on GitHub, as `owner/name`.
    public static let repository = "joaocarmo/anti-ai-tunes"
    /// The page the menu item opens, fixed so that text from the response never becomes a link.
    public static let releasePage = URL(string: "https://github.com/\(repository)/releases/latest")!
    /// GitHub's newest published release, without drafts and pre-releases.
    static let latestRelease = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    static let maxBytes = 1_000_000

    /// The latest release from the last check that succeeded.
    private(set) var latest: Version?
    @ObservationIgnored private var isChecking = false
    @ObservationIgnored private let current: Version?
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let http: any HTTPClient
    @ObservationIgnored private let clock: any TimeSource

    /// Creates a checker for the running app's `version`, such as `CFBundleShortVersionString`.
    public init(version: String?, settings: AppSettings, http: any HTTPClient, clock: any TimeSource) {
        current = version.flatMap(Version.init)
        self.settings = settings
        self.http = http
        self.clock = clock
    }

    /// The menu item's label when a newer release exists and the user allows checks, or nil.
    public var menuItem: String? {
        guard settings.checksForUpdates, let latest, let current, current < latest else { return nil }
        return "Update to Version \(latest)…"
    }

    /// Asks GitHub for the latest release, unless checks are off or a check is running.
    ///
    /// A failure keeps the last result.
    public func check() async {
        guard settings.checksForUpdates, !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        guard let response = try? await http.get(Self.latestRelease, etag: nil, maxBytes: Self.maxBytes),
            response.status == 200,
            let release = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
            let tag = release["tag_name"] as? String,
            let version = Version(tag)
        else { return }
        latest = version
    }

    /// Checks now and then every 24 hours, until the clock's sleep throws.
    ///
    /// It keeps running while checks are off, so turning them on later needs no restart.
    public func run() async {
        repeat { await check() } while (try? await clock.sleep(seconds: 86_400)) != nil
    }
}

/// A release version: 3 numbers, with an optional `v` before them.
struct Version: Comparable, CustomStringConvertible {
    let numbers: [Int]

    init?(_ text: String) {
        let fields = (text.hasPrefix("v") ? text.dropFirst() : Substring(text))
            .split(separator: ".", omittingEmptySubsequences: false)
        let numbers = fields.compactMap { Int($0) }
        guard fields.count == 3, numbers.count == 3 else { return nil }
        self.numbers = numbers
    }

    static func < (lhs: Version, rhs: Version) -> Bool { lhs.numbers.lexicographicallyPrecedes(rhs.numbers) }

    var description: String { numbers.map(String.init).joined(separator: ".") }
}
