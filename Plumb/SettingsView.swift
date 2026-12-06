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

    var body: some View {
        VStack(spacing: 0) {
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
                Spacer()
                Button("Reset to Defaults") {
                    appState.resetShortcutsToDefaults()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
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

