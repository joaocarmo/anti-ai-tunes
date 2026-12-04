import AntiAITunesCore
import SwiftUI

/// The Settings window.
struct SettingsView: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Toggle(
                "Open at login",
                isOn: Binding(get: { settings.launchAtLogin }, set: { settings.setLaunchAtLogin($0) }))
            if let note = settings.launchAtLoginNote {
                Text(note)
            }
            Stepper(value: $settings.notificationCap, in: AppSettings.notificationCapRange) {
                LabeledContent("Notifications per song each day", value: settings.notificationCapLabel)
            }
            .accessibilityValue(settings.notificationCapLabel)
            Toggle(isOn: $settings.dislikesRatedSongs) {
                Text("Dislike songs you rated")
                Text("When this is off, songs you favourited or disliked are skipped but not disliked.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .onAppear { settings.refreshLaunchAtLogin() }
    }
}

/// The menu item that opens the Settings window in front of other windows.
struct SettingsMenuItem: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("Settings…") {
            // A menu-bar app is not active, so its window would open behind others.
            NSApplication.shared.activate()
            openSettings()
        }
        .keyboardShortcut(",")
    }
}
