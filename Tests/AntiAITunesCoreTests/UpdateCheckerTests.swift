import Foundation
import Testing

@testable import AntiAITunesCore

@MainActor
struct UpdateCheckerTests {
    let log = EventLog()
    let settings = temporarySettings()

    func makeChecker(
        _ responses: [Result<HTTPResponse, any Error>], version: String? = "0.12.0", clock: FakeClock? = nil
    ) -> (UpdateChecker, FakeHTTP) {
        let http = FakeHTTP(log: log, responses: responses)
        let checker = UpdateChecker(
            version: version, settings: settings, http: http, clock: clock ?? FakeClock(log: log))
        return (checker, http)
    }

    func release(_ tag: String) -> Result<HTTPResponse, any Error> {
        .success(HTTPResponse(status: 200, etag: nil, body: Data(#"{"tag_name": "\#(tag)", "draft": false}"#.utf8)))
    }

    @Test func offersANewerRelease() async {
        let (checker, _) = makeChecker([release("v0.13.1")])
        #expect(checker.menuItem == nil)
        await checker.check()
        #expect(checker.menuItem == "Update to Version 0.13.1…")
        #expect(log.events == ["get etag=none max=1000000"])
    }

    @Test func comparesEachNumber() async {
        let (checker, _) = makeChecker([release("v0.10.0")], version: "0.9.0")
        await checker.check()
        #expect(checker.menuItem == "Update to Version 0.10.0…")
    }

    @Test(arguments: ["v0.12.0", "v0.11.9", "0.9.0"])
    func offersNothingForTheSameOrAnOlderRelease(tag: String) async {
        let (checker, _) = makeChecker([release(tag)])
        await checker.check()
        #expect(checker.menuItem == nil)
    }

    @Test(arguments: [nil, "", "0.12", "0.12.0.1", "x.12.0", "1..0", "0.12.0-rc.1"])
    func offersNothingForAnUnreadableAppVersion(version: String?) async {
        let (checker, _) = makeChecker([release("v9.0.0")], version: version)
        await checker.check()
        #expect(checker.menuItem == nil)
    }

    @Test(arguments: [
        HTTPResponse(status: 404, etag: nil, body: Data()),
        HTTPResponse(status: nil, etag: nil, body: Data()),
        HTTPResponse(status: 200, etag: nil, body: Data("not json".utf8)),
        HTTPResponse(status: 200, etag: nil, body: Data("[]".utf8)),
        HTTPResponse(status: 200, etag: nil, body: Data(#"{"name": "v9.0.0"}"#.utf8)),
        HTTPResponse(status: 200, etag: nil, body: Data(#"{"tag_name": "nightly"}"#.utf8)),
        HTTPResponse(status: 200, etag: nil, body: Data(#"{"tag_name": "v9.0.0-rc.1"}"#.utf8)),
    ])
    func keepsTheLastResultWhenACheckFails(response: HTTPResponse) async {
        let (checker, _) = makeChecker([release("v0.13.0"), .success(response), .failure(CancellationError())])
        await checker.check()
        await checker.check()
        #expect(checker.menuItem == "Update to Version 0.13.0…")
        await checker.check()
        #expect(checker.menuItem == "Update to Version 0.13.0…")
    }

    @Test func checksNothingWhileOff() async {
        settings.checksForUpdates = false
        let (checker, _) = makeChecker([release("v0.13.0")])
        await checker.check()
        #expect(log.events.isEmpty)
        settings.checksForUpdates = true
        await checker.check()
        #expect(checker.menuItem == "Update to Version 0.13.0…")
    }

    @Test func hidesTheItemWhenTurnedOff() async {
        let (checker, _) = makeChecker([release("v0.13.0")])
        await checker.check()
        settings.checksForUpdates = false
        #expect(checker.menuItem == nil)
    }

    @Test func runsOneCheckAtATime() async {
        let (checker, http) = makeChecker([release("v0.13.0")])
        http.onGet = { await checker.check() }
        await checker.check()
        #expect(log.events == ["get etag=none max=1000000"])
        #expect(checker.menuItem == "Update to Version 0.13.0…")
    }

    @Test func checksEveryDay() async {
        let clock = FakeClock(log: log)
        clock.sleepsLeft = 1
        let (checker, _) = makeChecker([release("v0.13.0"), release("v0.13.1")], clock: clock)
        await checker.run()
        #expect(
            log.events == [
                "get etag=none max=1000000", "sleep 86400", "get etag=none max=1000000", "sleep 86400",
            ])
        #expect(checker.menuItem == "Update to Version 0.13.1…")
    }

    @Test func savesTheSwitch() {
        let defaults = MemoryStorage()
        #expect(temporarySettings(defaults).checksForUpdates)
        temporarySettings(defaults).checksForUpdates = false
        #expect(temporarySettings(defaults).checksForUpdates == false)
    }
}
