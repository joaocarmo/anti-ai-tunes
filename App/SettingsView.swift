import AntiAITunesCore
import SwiftUI

/// The Settings window: toolbar panes for general settings, the lists and the user's decisions.
struct SettingsView: View {
    @Bindable var settings: AppSettings
    let refresher: SourceRefresher
    let coordinator: MatchCoordinator
    let updates: UpdateChecker

    // The toolbar gets its background from the scroll content under it, so each pane's scroll view reaches the toolbar.
    var body: some View {
        TabView(selection: $settings.settingsPane) {
            GeneralPane(settings: settings, updates: updates)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsPane.general)
            ListsPane(refresher: refresher)
                .tabItem { Label("Lists", systemImage: "list.bullet") }
                .tag(SettingsPane.lists)
            ArtistsPane(coordinator: coordinator)
                .tabItem { Label("Artists", systemImage: "person.2") }
                .tag(SettingsPane.artists)
        }
        .scrollEdgeEffectStyle(.hard, for: .top)
        .frame(width: 560)
    }
}

/// General settings.
struct GeneralPane: View {
    @Bindable var settings: AppSettings
    let updates: UpdateChecker

    var body: some View {
        Form {
            Toggle(
                "Open at login",
                isOn: Binding(get: { settings.launchAtLogin }, set: { settings.setLaunchAtLogin($0) }))
            if let note = settings.launchAtLoginNote {
                Text(note)
            }
            Stepper(value: $settings.notificationCapPosition, in: AppSettings.notificationCapPositions) {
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
            .disabled(!settings.dislikesApply)
            Toggle(isOn: $settings.checksForUpdates) {
                Text("Check for updates")
                Text("Once a day, the app asks GitHub for the latest version.")
            }
            // The checker sends nothing while the switch is off.
            .onChange(of: settings.checksForUpdates) { Task { await updates.check() } }
        }
        .formStyle(.grouped)
        .onAppear { settings.refreshLaunchAtLogin() }
    }
}

/// The registries with their lists, and the lists the user added, with buttons to add, edit, remove and refresh them.
struct ListsPane: View {
    let refresher: SourceRefresher
    @State private var selection: ListRowID?
    @State private var form: SourceForm?
    @State private var registryForm: RegistryForm?
    @State private var confirmsRemoval = false

    var body: some View {
        let removal = refresher.removal(for: selection)
        List(selection: $selection) {
            ForEach(refresher.sections) { section in
                if let registry = section.registry {
                    RegistryGroup(registry: registry, lists: section.lists, refresher: refresher)
                }
                // An empty section header can take up space, so only a section with a title gets one.
                if let title = section.title {
                    Section(title) {
                        ForEach(section.lists) { row in ListRowView(row: row, refresher: refresher) }
                    }
                }
            }
        }
        .contextMenu(forSelectionType: ListRowID.self) { _ in
        } primaryAction: { ids in
            edit(ids.first)
        }
        .frame(minHeight: 420)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Menu {
                    Button("Add List…") { form = SourceForm() }
                    Button("Add Registry…") { registryForm = RegistryForm() }
                } label: {
                    IconLabel(title: "Add", systemImage: "plus")
                }
                .fixedSize()
                .help("Add")
                Button {
                    confirmsRemoval = true
                } label: {
                    IconLabel(title: "Remove", systemImage: "minus")
                }
                .help("Remove")
                .disabled(!removal.canChange)
                Button("Edit…") { edit(selection) }
                    .disabled(!removal.canChange)
                Spacer()
                Button("Use All Lists") { Task { await refresher.useAllLists() } }
                Button("Refresh Now") { Task { await refresher.refreshAll() } }
                    .disabled(refresher.isRefreshing)
            }
            .labelStyle(.iconOnly)
            .padding()
        }
        .sheet(item: $form) { form in SourceSheet(form: form, refresher: refresher) }
        .sheet(item: $registryForm) { form in RegistrySheet(form: form, refresher: refresher) }
        .confirmationDialog(removal.title, isPresented: $confirmsRemoval) {
            Button("Remove", role: .destructive) {
                let removed = selection
                selection = nil
                Task { await refresher.remove(removed) }
            }
        } message: {
            Text(removal.message)
        }
    }

    /// Opens the sheet for the list or registry in the row with `id`.
    ///
    /// A registry's list has no sheet.
    private func edit(_ id: ListRowID?) {
        form = refresher.form(for: id)
        registryForm = refresher.registryForm(for: id)
    }
}

/// A registry's row, which expands to show its lists.
struct RegistryGroup: View {
    let registry: ListRow
    let lists: [ListRow]
    let refresher: SourceRefresher
    @State private var isExpanded = true

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            ForEach(lists) { row in ListRowView(row: row, refresher: refresher) }
        } label: {
            ListRowView(row: registry, refresher: refresher).tag(registry.id)
        }
    }
}

/// A row of the Lists pane, with a switch for a registry's list.
struct ListRowView: View {
    let row: ListRow
    let refresher: SourceRefresher

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(row.title)
                ForEach(Array(row.details.enumerated()), id: \.offset) { _, facts in FactsView(facts: facts) }
                if let note = row.note {
                    Text(note).foregroundStyle(.secondary)
                }
                if let error = row.error {
                    Text(error).foregroundStyle(.red)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if let homepage = row.homepage {
                Link("Website", destination: homepage)
            }
            if let isOn = row.isOn {
                Toggle(
                    row.title,
                    isOn: Binding(get: { isOn }, set: { on in Task { await refresher.setOn(row.id, isOn: on) } })
                )
                .toggleStyle(.switch)
                .labelsHidden()
            }
        }
    }
}

/// A line of facts about a row, with space between them.
struct FactsView: View {
    let facts: [String]

    var body: some View {
        HStack(spacing: 12) {
            ForEach(Array(facts.enumerated()), id: \.offset) { _, fact in Text(fact) }
        }
        .foregroundStyle(.secondary)
    }
}

/// The artists the user marked as AI or Not AI, with buttons to remove a decision and to report an AI artist.
struct ArtistsPane: View {
    let coordinator: MatchCoordinator
    @State private var selection: String?
    @State private var confirmsRemoval = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        List(coordinator.decisions, selection: $selection) { decision in
            VStack(alignment: .leading) {
                Text(decision.title)
                FactsView(facts: decision.details)
            }
            .accessibilityElement(children: .combine)
        }
        .overlay {
            if let placeholder = Decision.placeholder(for: coordinator.decisions) {
                ContentUnavailableView("No Artists", systemImage: "person.2", description: Text(placeholder))
            }
        }
        .frame(minHeight: 180)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button {
                    confirmsRemoval = true
                } label: {
                    IconLabel(title: "Remove Decision", systemImage: "minus")
                }
                .help("Remove Decision")
                .disabled(selection == nil)
                Spacer()
                Button("Report…") {
                    if let url = coordinator.reportURL(for: selection) { openURL(url) }
                }
                .disabled(coordinator.reportURL(for: selection) == nil)
            }
            .labelStyle(.iconOnly)
            .padding()
        }
        .confirmationDialog("Remove this decision?", isPresented: $confirmsRemoval) {
            Button("Remove", role: .destructive) {
                coordinator.removeDecision(selection)
                selection = nil
            }
        } message: {
            Text("The app will use only the lists to match this artist.")
        }
    }
}

/// An icon-only button label in a square frame, so "plus" and "minus" buttons get the same size.
struct IconLabel: View {
    let title: LocalizedStringKey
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
                TextField("Address", text: $form.url, prompt: Text(verbatim: "https://"))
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

/// The sheet that adds a registry or edits its address.
struct RegistrySheet: View {
    @State var form: RegistryForm
    let refresher: SourceRefresher
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading) {
            Text(form.title).font(.headline)
            Form {
                TextField("Address", text: $form.url, prompt: Text(verbatim: "https://"))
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
    let title: LocalizedStringKey
    /// Runs before the window opens, for example to choose its pane.
    let choosePane: () -> Void

    init(title: LocalizedStringKey = "Settings…", choosePane: @escaping () -> Void = {}) {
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
