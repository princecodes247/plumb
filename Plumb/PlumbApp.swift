import SwiftUI

@main
struct PlumbApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent(appState: appState)
        } label: {
            menuBarLabel
                .accessibilityLabel("Plumb")
        }

        Settings {
            SettingsView(appState: appState)
        }
    }

    @ViewBuilder
    private var menuBarLabel: some View {
        if !appState.hasAccessibilityPermission || appState.eventTapStatus == .failedToCreate {
            Image(systemName: "exclamationmark.triangle")
        } else {
            Image("MenuBarIcon")
                .opacity(appState.isEnabled ? 1.0 : 0.45)
        }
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

        Button("Settings…") {
            SettingsWindowController.shared.show(appState: appState)
        }
        .keyboardShortcut(",", modifiers: .command)

        Button("Quit Plumb") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q", modifiers: .command)
    }
}

/// Manages a dedicated `NSWindow` for Settings so `LSUIElement` menu-bar clicks always bring it to front.
private final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show(appState: AppState) {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(appState: appState))
            let win = NSWindow(contentViewController: hosting)
            win.title = "Plumb Settings"
            win.styleMask = [.titled, .closable, .miniaturizable]
            win.isReleasedWhenClosed = false
            win.center()
            window = win
        }

        DispatchQueue.main.async { [weak self] in
            guard let win = self?.window else { return }
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
            win.orderFrontRegardless()
        }
    }
}
