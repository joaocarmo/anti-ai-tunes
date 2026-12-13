import AntiAITunesCore
import Foundation
import ServiceManagement

/// Sends HTTP requests with URLSession.
@MainActor
struct URLSessionHTTPClient: HTTPClient {
    func get(_ url: URL, etag: String?, maxBytes: Int) async throws -> HTTPResponse {
        // Without this, URLCache can answer with a cached 200 instead of passing the 304 through.
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        // An idle timeout: a host that stops answering must not hold up the other lists for the default 60 seconds.
        request.timeoutInterval = 15
        request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let http = response as? HTTPURLResponse
        let body = try await HTTPBody.collect(bytes, limit: maxBytes)
        return HTTPResponse(status: http?.statusCode, etag: http?.value(forHTTPHeaderField: "ETag"), body: body)
    }
}

/// The system time.
@MainActor
struct SystemClock: TimeSource {
    var now: Date { Date() }

    func sleep(seconds: Double) async throws {
        try await Task.sleep(for: .seconds(seconds))
    }
}

/// Opens the app at login with `SMAppService.mainApp`.
@MainActor
struct MainAppLoginItem: LoginItem {
    var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    func register() throws {
        try SMAppService.mainApp.register()
    }

    func unregister() throws {
        try SMAppService.mainApp.unregister()
    }
}
