import AppKit
import KeyboardShortcuts
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var appState: AppState

    var body: some View {
        TabView {
            GeneralSettingsTab(appState: appState)
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }

            ShortcutsSettingsTab(appState: appState)
                .tabItem {
                    Label("Shortcuts", systemImage: "keyboard")
                }

            ExcludedAppsSettingsTab(appState: appState)
                .tabItem {
                    Label("Excluded Apps", systemImage: "app.badge.checkmark")
                }
        }
        .frame(width: 480, height: 460)
    }
}

// MARK: - General

private struct GeneralSettingsTab: View {
    @ObservedObject var appState: AppState

    var body: some View {
        Form {
            Section("Behavior") {
                Toggle("Enable Plumb", isOn: $appState.isEnabled)
                Toggle("Launch at Login", isOn: $appState.launchAtLogin)
                Toggle(
                    "Option-click green button enters native fullscreen",
                    isOn: $appState.optionPassthrough
                )
                Toggle(
                    "Snap windows when dragged to screen edges",
                    isOn: $appState.snapAreasEnabled
                )
            }

            Section("Permissions & Status") {
                HStack {
                    Label {
                        Text("Accessibility")
                    } icon: {
                        Image(systemName: appState.hasAccessibilityPermission
                              ? "checkmark.circle.fill"
                              : "exclamationmark.triangle.fill")
                        .foregroundStyle(appState.hasAccessibilityPermission ? .green : .orange)
                    }
                    Spacer()
                    if appState.hasAccessibilityPermission {
                        Text("Granted")
                            .foregroundStyle(.secondary)
                    } else {
                        Button("Open Settings") {
                            PermissionsManager.openAccessibilitySettings()
                        }
                        Button("Recheck") {
                            appState.refreshPermissions()
                        }
                    }
                }

                HStack {
                    Label {
                        Text("Green-Button Tap")
                    } icon: {
                        Image(systemName: tapStatusIcon)
                            .foregroundStyle(tapStatusColor)
                    }
                    Spacer()
                    Text(tapStatusText)
                        .foregroundStyle(.secondary)
                    if appState.eventTapStatus == .failedToCreate {
                        Button("Input Monitoring") {
                            PermissionsManager.openInputMonitoringSettings()
                        }
                    }
                    if appState.isEnabled && appState.hasAccessibilityPermission {
                        Button("Restart") {
                            appState.restartEventTap()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 4)
    }

    private var tapStatusIcon: String {
        switch appState.eventTapStatus {
        case .active, .reenabledAfterTimeout:
            return "checkmark.circle.fill"
        case .stopped:
            return "pause.circle.fill"
        case .failedToCreate:
            return "xmark.octagon.fill"
        }
    }

    private var tapStatusColor: Color {
        switch appState.eventTapStatus {
        case .active: return .green
        case .reenabledAfterTimeout: return .yellow
        case .stopped: return .secondary
        case .failedToCreate: return .red
        }
    }

    private var tapStatusText: String {
        switch appState.eventTapStatus {
        case .active: return "Active"
        case .reenabledAfterTimeout: return "Auto-recovered"
        case .stopped: return "Paused"
        case .failedToCreate: return "Failed (Check Permissions)"
        }
    }
}

// MARK: - Shortcuts

private struct ShortcutsSettingsTab: View {
    @ObservedObject var appState: AppState
    @State private var showingNewProfileSheet = false
    @State private var newProfileName = ""
    @State private var copyCurrentOnNew = true
    @State private var statusMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker("Profile", selection: Binding(
                    get: { appState.activeProfileID },
                    set: { appState.selectProfile($0) }
                )) {
                    ForEach(appState.shortcutProfiles) { profile in
                        Text(profile.name).tag(profile.id)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 200)

                Button {
                    newProfileName = ""
                    copyCurrentOnNew = true
                    showingNewProfileSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .help("New Profile")

                Button {
                    appState.deleteActiveProfile()
                } label: {
                    Image(systemName: "trash")
                }
                .disabled(appState.shortcutProfiles.count <= 1)
                .help("Delete Active Profile")

                Spacer()

                if let statusMessage {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()

            Form {
                Section("Primary") {
                    ForEach(WindowLayout.primaryLayouts) { layout in
                        ShortcutRow(layout: layout)
                    }
                }

                Section("Thirds") {
                    ForEach(WindowLayout.thirdLayouts) { layout in
                        ShortcutRow(layout: layout)
                    }
                }

                Section("Quarters") {
                    ForEach(WindowLayout.quarterLayouts) { layout in
                        ShortcutRow(layout: layout)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Menu("Import / Export") {
                    Button("Import from Rectangle App") {
                        if let count = appState.importFromInstalledRectangle() {
                            statusMessage = "Imported \(count) shortcuts from Rectangle"
                        } else {
                            statusMessage = "No Rectangle shortcuts found"
                        }
                    }
                    Button("Import Rectangle Config (.json)…") {
                        importRectangleJSON()
                    }
                    Divider()
                    Button("Import Plumb Profile (.json)…") {
                        importPlumbJSON()
                    }
                    Button("Export Current Profile (.json)…") {
                        exportPlumbJSON()
                    }
                }

                Spacer()

                Button("Reset to Defaults") {
                    appState.resetShortcutsToDefaults()
                    statusMessage = "Reset to defaults"
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .sheet(isPresented: $showingNewProfileSheet) {
            VStack(alignment: .leading, spacing: 12) {
                Text("New Shortcut Profile")
                    .font(.headline)
                TextField("Profile Name", text: $newProfileName)
                    .textFieldStyle(.roundedBorder)
                Toggle("Copy shortcuts from current profile", isOn: $copyCurrentOnNew)
                HStack {
                    Spacer()
                    Button("Cancel") {
                        showingNewProfileSheet = false
                    }
                    Button("Create") {
                        appState.createProfile(name: newProfileName, copyCurrent: copyCurrentOnNew)
                        showingNewProfileSheet = false
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(20)
            .frame(width: 300)
        }
    }

    private func importRectangleJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            if let count = appState.importFromRectangleJSON(url: url) {
                statusMessage = "Imported \(count) shortcuts"
            } else {
                statusMessage = "Could not parse Rectangle JSON"
            }
        }
    }

    private func importPlumbJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            if let name = appState.importPlumbProfile(url: url) {
                statusMessage = "Imported \"\(name)\""
            } else {
                statusMessage = "Invalid Plumb profile JSON"
            }
        }
    }

    private func exportPlumbJSON() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        let safeName = (appState.activeProfile?.name ?? "PlumbProfile")
            .replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = "\(safeName).json"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try appState.exportActiveProfile(to: url)
                statusMessage = "Exported \"\(safeName)\""
            } catch {
                statusMessage = "Export failed"
            }
        }
    }
}

private struct ShortcutRow: View {
    let layout: WindowLayout

    var body: some View {
        HStack {
            Text(layout.title)
            Spacer()
            KeyboardShortcuts.Recorder(for: layout.shortcutName)
        }
    }
}

// MARK: - Excluded Apps

private struct ExcludedAppsSettingsTab: View {
    @ObservedObject var appState: AppState
    @State private var selection: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Plumb ignores green-button clicks and global shortcuts in these apps.")
                .font(.callout)
                .foregroundStyle(.secondary)

            List(selection: $selection) {
                if appState.excludedBundleIDs.isEmpty {
                    Text("No excluded apps")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 24)
                } else {
                    ForEach(appState.excludedBundleIDs, id: \.self) { bundleID in
                        ExcludedAppRow(bundleID: bundleID)
                            .tag(bundleID)
                    }
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))

            HStack {
                Button("Add App…") {
                    pickApplication()
                }

                Menu("Add Running App") {
                    let candidates = runningAppCandidates()
                    if candidates.isEmpty {
                        Text("No other running apps")
                    } else {
                        ForEach(candidates, id: \.bundleID) { app in
                            Button(app.name) {
                                appState.addExcludedBundleID(app.bundleID)
                            }
                        }
                    }
                }

                Spacer()

                Button("Remove") {
                    if let selected = selection,
                       let idx = appState.excludedBundleIDs.firstIndex(of: selected) {
                        appState.removeExcludedBundleIDs(at: IndexSet(integer: idx))
                        selection = nil
                    }
                }
                .disabled(selection == nil)
            }
        }
        .padding(16)
    }

    private func pickApplication() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")

        if panel.runModal() == .OK,
           let url = panel.url,
           let bundleID = Bundle(url: url)?.bundleIdentifier {
            appState.addExcludedBundleID(bundleID)
        }
    }

    private func runningAppCandidates() -> [(name: String, bundleID: String)] {
        let excluded = Set(appState.excludedBundleIDs)
        let ownBundleID = Bundle.main.bundleIdentifier
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> (String, String)? in
                guard let bundleID = app.bundleIdentifier,
                      bundleID != ownBundleID,
                      !excluded.contains(bundleID)
                else { return nil }
                return (app.localizedName ?? bundleID, bundleID)
            }
            .sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
    }
}

private struct ExcludedAppRow: View {
    let bundleID: String

    var body: some View {
        let info = resolveAppInfo(bundleID: bundleID)
        HStack(spacing: 10) {
            Image(nsImage: info.icon)
                .resizable()
                .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(info.name)
                    .fontWeight(.medium)
                Text(bundleID)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func resolveAppInfo(bundleID: String) -> (name: String, icon: NSImage) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let name = FileManager.default.displayName(atPath: url.path)
                .replacingOccurrences(of: ".app", with: "")
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            return (name, icon)
        }
        return (bundleID, NSWorkspace.shared.icon(for: .application))
    }
}

