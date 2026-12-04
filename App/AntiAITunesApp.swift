import AntiAITunesCore
import SwiftUI

@main
struct AntiAITunesApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra("Anti-AI Tunes", systemImage: "music.note") {
            ForEach(Array(model.menu.lines.enumerated()), id: \.offset) { _, line in
                Text(line)
            }
            if let skip = model.coordinator.lastSkip, let label = model.menu.notAI {
                Button(label) { Task { await model.coordinator.notAI(skip) } }
            }
            Divider()
            Menu("AI list") {
                ForEach(Array(model.menu.listDetails.enumerated()), id: \.offset) { _, line in
                    Text(line)
                }
            }
            if let warning = model.menu.warning {
                Text(warning)
            }
            if let warning = model.menu.notificationWarning {
                Text(warning)
                Button("Open Notification Settings…") { NSWorkspace.shared.open(model.menu.notificationSettings) }
            }
            Divider()
            SettingsMenuItem()
            Button("Quit Anti-AI Tunes") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
        Settings {
            SettingsView(settings: model.settings)
        }
    }
}

@MainActor
@Observable
final class AppModel {
    let store: Store
    let refresher: ListRefresher
    let coordinator: MatchCoordinator
    let settings: AppSettings
    var notifications: NotificationAccess?
    var menu: MenuState {
        MenuState(
            nowPlaying: coordinator.nowPlaying, list: refresher.list, lastSkip: coordinator.lastSkip,
            failure: store.failure, notifications: notifications, bundleID: Bundle.main.bundleIdentifier)
    }
    @ObservationIgnored private var observer: MusicObserverAdapter?
    @ObservationIgnored private var activation: NSObjectProtocol?
    @ObservationIgnored private var menuOpening: NSObjectProtocol?

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let store = Store(directory: support.appendingPathComponent("AntiAITunes"))
        let refresher = ListRefresher(store: store, http: URLSessionHTTPClient(), clock: SystemClock())
        // Created here, in `App.init`, because the notification delegate must be set before launch finishes.
        let notifier = NotifierAdapter()
        let settings = AppSettings(defaults: UserDefaults.standard, loginItem: MainAppLoginItem())
        let coordinator = MatchCoordinator(
            music: MusicControllerAdapter(), notifier: notifier, store: store, clock: SystemClock(),
            settings: settings, listed: { refresher.names })
        self.store = store
        self.refresher = refresher
        self.coordinator = coordinator
        self.settings = settings
        refresher.onChange = { coordinator.recheck() }
        notifier.onNotAI = { skip in Task { await coordinator.notAI(skip) } }
        notifier.onAccess = { [weak self] in self?.notifications = $0 }
        // The user may change notification and login item settings while the app runs.
        activation = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                notifier.refreshAccess()
                settings.refreshLaunchAtLogin()
            }
        }
        // Opening the menu-bar menu does not activate the app.
        menuOpening = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { notifier.refreshAccess() } }
        observer = MusicObserverAdapter { coordinator.handle($0) }
        settings.registerOnFirstLaunch()
        coordinator.start()
        Task { await refresher.run() }
    }
}
