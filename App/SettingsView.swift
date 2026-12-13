import AntiAITunesCore
import SwiftUI

/// The Settings window: toolbar panes for general settings, the lists and the user's decisions.
struct SettingsView: View {
    @Bindable var settings: AppSettings
    let refresher: SourceRefresher
    let coordinator: MatchCoordinator

    var body: some View {
        TabView(selection: $settings.settingsPane) {
            GeneralPane(settings: settings)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsPane.general)
            ListsPane(refresher: refresher)
                .tabItem { Label("Lists", systemImage: "list.bullet") }
                .tag(SettingsPane.lists)
            ArtistsPane(coordinator: coordinator)
                .tabItem { Label("Artists", systemImage: "person.2") }
                .tag(SettingsPane.artists)
        }
        .frame(width: 480)
    }
}

/// General settings.
struct GeneralPane: View {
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
            Picker("When a song is by an AI artist", selection: $settings.matchAction) {
                ForEach(MatchAction.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Stepper(
                value: $settings.actionDelay, in: AppSettings.actionDelayRange, step: AppSettings.actionDelayStep
            ) {
                LabeledContent("Wait before acting", value: settings.actionDelayLabel)
            }
            .accessibilityValue(settings.actionDelayLabel)
            Toggle(isOn: $settings.dislikesRatedSongs) {
                Text("Dislike songs you rated")
                Text("When this is off, songs you favourited or disliked are skipped but not disliked.")
            }
        }
        .formStyle(.grouped)
        .onAppear { settings.refreshLaunchAtLogin() }
    }
}

/// The subscribed lists, with buttons to add, edit, remove and refresh them.
struct ListsPane: View {
    let refresher: SourceRefresher
    @State private var selection: Int64?
    @State private var form: SourceForm?
    @State private var confirmsRemoval = false

    var body: some View {
        VStack(alignment: .leading) {
            List(refresher.rows, selection: $selection) { row in
                VStack(alignment: .leading) {
                    Text(row.title)
                    Text(row.detail).foregroundStyle(.secondary)
                    if let error = row.error {
                        Text(error).foregroundStyle(.red)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            .contextMenu(forSelectionType: Int64.self) { _ in
            } primaryAction: { ids in
                form = refresher.form(for: ids.first)
            }
            .frame(minHeight: 180)
            HStack {
                Button {
                    form = SourceForm()
                } label: {
                    IconLabel(title: "Add List", systemImage: "plus")
                }
                Button {
                    confirmsRemoval = true
                } label: {
                    IconLabel(title: "Remove List", systemImage: "minus")
                }
                .disabled(selection == nil)
                Button("Edit List…") { form = refresher.form(for: selection) }
                    .disabled(selection == nil)
                Spacer()
                Button("Refresh Now") { Task { await refresher.refreshAll() } }
                    .disabled(refresher.isRefreshing)
            }
            .labelStyle(.iconOnly)
        }
        .padding()
        .sheet(item: $form) { form in SourceSheet(form: form, refresher: refresher) }
        .confirmationDialog("Remove this list?", isPresented: $confirmsRemoval) {
            Button("Remove", role: .destructive) {
                refresher.remove(id: selection)
                selection = nil
            }
        } message: {
            Text("The app stops skipping the artists that only this list names.")
        }
    }
}

/// The artists the user marked as AI or Not AI, with buttons to remove a decision and to report an AI artist.
struct ArtistsPane: View {
    let coordinator: MatchCoordinator
    @State private var selection: String?
    @State private var confirmsRemoval = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading) {
            List(coordinator.decisions, selection: $selection) { decision in
                VStack(alignment: .leading) {
                    Text(decision.title)
                    Text(decision.detail).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            .overlay {
                if let placeholder = Decision.placeholder(for: coordinator.decisions) {
                    ContentUnavailableView("No Artists", systemImage: "person.2", description: Text(placeholder))
                }
            }
            .frame(minHeight: 180)
            HStack {
                Button {
                    confirmsRemoval = true
                } label: {
                    IconLabel(title: "Remove Decision", systemImage: "minus")
                }
                .disabled(selection == nil)
                Spacer()
                Button("Report…") {
                    if let url = coordinator.reportURL(for: selection) { openURL(url) }
                }
                .disabled(coordinator.reportURL(for: selection) == nil)
            }
            .labelStyle(.iconOnly)
        }
        .padding()
        .confirmationDialog("Remove this decision?", isPresented: $confirmsRemoval) {
            Button("Remove", role: .destructive) {
                coordinator.removeDecision(selection)
                selection = nil
            }
        } message: {
            Text("The app matches this artist only through the lists again.")
        }
    }
}

/// An icon-only button label in a square frame, so "plus" and "minus" buttons get the same size.
struct IconLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage).frame(width: 16, height: 16)
    }
}

/// The sheet that adds or edits a list.
struct SourceSheet: View {
    @State var form: SourceForm
    let refresher: SourceRefresher
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading) {
            Text(form.title).font(.headline)
            Form {
                TextField("Address", text: $form.url, prompt: Text("https://"))
                Picker("Format", selection: $form.format) {
                    ForEach(SourceFormat.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                if form.needsField {
                    TextField(form.fieldLabel, text: $form.field)
                }
                if let problem = refresher.problem(form) {
                    Text(problem).foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    let form = form
                    Task { await refresher.save(form) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(refresher.problem(form) != nil)
            }
        }
        .padding()
        .frame(width: 420)
    }
}

/// A menu item that opens the Settings window in front of other windows.
struct SettingsMenuItem: View {
    @Environment(\.openSettings) private var openSettings
    let title: String
    /// Runs before the window opens, for example to choose its pane.
    let choosePane: () -> Void

    init(title: String = "Settings…", choosePane: @escaping () -> Void = {}) {
        self.title = title
        self.choosePane = choosePane
    }

    var body: some View {
        Button(title) {
            choosePane()
            // A menu-bar app is not active, so its window would open behind others.
            NSApplication.shared.activate()
            openSettings()
        }
    }
}
