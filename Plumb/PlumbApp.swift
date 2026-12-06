import SwiftUI

@main
struct PlumbApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent(appState: appState)
        } label: {
            Image(systemName: menuBarSymbol)
                .accessibilityLabel("Plumb")
        }

        Settings {
            SettingsView(appState: appState)
        }
    }

    private var menuBarSymbol: String {
        if !appState.hasAccessibilityPermission || appState.eventTapStatus == .failedToCreate {
            return "exclamationmark.triangle"
        }
        return appState.isEnabled
            ? "rectangle.arrowtriangle.2.outward"
            : "rectangle"
    }
}

private struct MenuBarContent: View {
    @ObservedObject var appState: AppState

    var body: some View {
        if !appState.hasAccessibilityPermission {
            Button("Grant Accessibility Permission…") {
                PermissionsManager.openAccessibilitySettings()
            }
            Button("Recheck Permission") {
                appState.refreshPermissions()
            }
            Divider()
        } else if appState.eventTapStatus == .failedToCreate {
            Button("Event Tap Failed — Open Input Monitoring…") {
                PermissionsManager.openInputMonitoringSettings()
            }
            Button("Restart Event Tap") {
                appState.restartEventTap()
            }
            Divider()
        }

        Toggle("Enable Plumb", isOn: $appState.isEnabled)

        Divider()

        Menu("Window Layouts") {
            ForEach(WindowLayout.primaryLayouts) { layout in
                Button(layout.title) {
                    appState.applyLayout(layout)
                }
            }
            Divider()
            ForEach(WindowLayout.thirdLayouts) { layout in
                Button(layout.title) {
                    appState.applyLayout(layout)
                }
            }
            Divider()
            ForEach(WindowLayout.quarterLayouts) { layout in
                Button(layout.title) {
                    appState.applyLayout(layout)
                }
            }
        }
        .disabled(!appState.isEnabled || !appState.hasAccessibilityPermission)

        Divider()

        if #available(macOS 14.0, *) {
            SettingsLink {
                Text("Settings…")
            }
            .keyboardShortcut(",", modifiers: .command)
        } else {
            Button("Settings…") {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                NSApp.activate(ignoringOtherApps: true)
            }
            .keyboardShortcut(",", modifiers: .command)
        }

        Button("Quit Plumb") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q", modifiers: .command)
    }
}
