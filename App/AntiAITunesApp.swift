import AntiAITunesCore
import SwiftUI

@main
struct AntiAITunesApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            if let warning = model.menu.warning {
                Text(warning)
                Text("To try again, quit and reopen the app.")
                Divider()
            }
            ForEach(Array(model.menu.lines.enumerated()), id: \.offset) { _, line in
                Text(line)
            }
            if let skip = model.coordinator.undoable, let label = model.menu.notAI {
                Button(label) { Task { await model.coordinator.notAI(skip) } }
            }
            if let track = model.coordinator.nowPlaying.currentTrack, let label = model.menu.markAI {
                Button(label) { model.coordinator.markAI(track) }
            }
            Divider()
            Menu("AI Lists") {
                ForEach(Array(model.menu.listDetails.enumerated()), id: \.offset) { _, line in
                    Text(line)
                }
                Divider()
                Button("Refresh Now") { Task { await model.refresher.refreshAll() } }
                    .disabled(model.refresher.isRefreshing)
                SettingsMenuItem(title: "Edit Lists…") { model.settings.settingsPane = .lists }
            }
            if let label = model.menu.notificationButton {
                Button(label) { NSWorkspace.shared.open(model.menu.notificationSettings) }
            }
            Divider()
            Button("About Anti-AI Tunes") {
                // A menu-bar app is not frontmost, so the panel would open behind other windows.
                NSApplication.shared.activate()
                NSApplication.shared.orderFrontStandardAboutPanel(options: [.credits: Self.credits])
            }
            if let label = model.updates.menuItem {
                Button(label) { NSWorkspace.shared.open(UpdateChecker.releasePage) }
            }
            Divider()
            SettingsMenuItem()
                .keyboardShortcut(",")
            Divider()
            Button("Quit Anti-AI Tunes") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            // The "Template" suffix makes AppKit tint the image for light and dark menu bars.
            Image(nsImage: NSImage(imageLiteralResourceName: "MenuBarIconTemplate"))
                .accessibilityLabel(Text(verbatim: "Anti-AI Tunes"))
        }
        Settings {
            SettingsView(
                settings: model.settings, refresher: model.refresher, coordinator: model.coordinator,
                updates: model.updates)
        }
    }
}

extension AntiAITunesApp {
    static let repository = "github.com/" + Project.repository

    static let credits = NSAttributedString(
        string: repository,
        attributes: [
            .link: URL(string: "https://" + repository)!,
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .paragraphStyle: {
                let style = NSMutableParagraphStyle()
                style.alignment = .center
                return style
            }(),
        ])
}

@MainActor
@Observable
final class AppModel {
    let store: Store
    let refresher: SourceRefresher
    let coordinator: MatchCoordinator
    let settings: AppSettings
    let updates: UpdateChecker
    var notifications: NotificationAccess?
    var menu: MenuState {
        MenuState(
            nowPlaying: coordinator.nowPlaying, sources: refresher.sources, listsFailed: refresher.hasErrors,
            undoable: coordinator.undoable, decisions: coordinator.decisions,
            failure: store.failure, notifications: notifications, bundleID: Bundle.main.bundleIdentifier)
    }
    @ObservationIgnored private var observer: MusicObserverAdapter?
    @ObservationIgnored private var activation: NSObjectProtocol?
    @ObservationIgnored private var menuOpening: NSObjectProtocol?

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let store = Store(directory: support.appendingPathComponent("AntiAITunes"))
        let refresher = SourceRefresher(store: store, http: URLSessionHTTPClient(), clock: SystemClock())
        // Created here, in `App.init`, because the notification delegate must be set before launch finishes.
        let notifier = NotifierAdapter()
        let settings = AppSettings(defaults: UserDefaults.standard, loginItem: MainAppLoginItem())
        let coordinator = MatchCoordinator(
            music: MusicControllerAdapter(), notifier: notifier, store: store, clock: SystemClock(),
            settings: settings, listed: { refresher.names })
        self.store = store
        self.refresher = refresher
        self.coordinator = coordinator
        let updates = UpdateChecker(
            version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String, settings: settings,
            http: URLSessionHTTPClient(), clock: SystemClock())
        self.settings = settings
        self.updates = updates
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
        coordinator.start()
        Task { await refresher.run() }
        Task { await updates.run() }
    }
}
