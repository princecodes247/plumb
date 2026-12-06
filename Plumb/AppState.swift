import AppKit
import Combine
import KeyboardShortcuts
import ServiceManagement

/// Central application coordinator managing permissions, event tap, hotkeys, and user preferences.
final class AppState: ObservableObject {
    private enum DefaultsKey {
        static let isEnabled = "plumb.isEnabled"
        static let optionPassthrough = "plumb.optionPassthrough"
        static let snapAreasEnabled = "plumb.snapAreasEnabled"
        static let excludedBundleIDs = "plumb.excludedBundleIDs"
        static let hasPromptedAccessibility = "plumb.hasPromptedAccessibility"
    }

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: DefaultsKey.isEnabled)
            syncActiveState()
        }
    }

    @Published var optionPassthrough: Bool {
        didSet {
            UserDefaults.standard.set(optionPassthrough, forKey: DefaultsKey.optionPassthrough)
            eventTapManager.optionPassthrough = optionPassthrough
        }
    }

    @Published var snapAreasEnabled: Bool {
        didSet {
            UserDefaults.standard.set(snapAreasEnabled, forKey: DefaultsKey.snapAreasEnabled)
            eventTapManager.snapAreasEnabled = snapAreasEnabled
            if !snapAreasEnabled {
                snapPreviewOverlay.hide()
            }
        }
    }

    @Published var excludedBundleIDs: [String] {
        didSet {
            UserDefaults.standard.set(excludedBundleIDs, forKey: DefaultsKey.excludedBundleIDs)
            eventTapManager.excludedBundleIDs = Set(excludedBundleIDs)
        }
    }

    @Published var launchAtLogin: Bool {
        didSet {
            updateLoginItem(enabled: launchAtLogin)
        }
    }

    @Published private(set) var hasAccessibilityPermission: Bool
    @Published private(set) var eventTapStatus: EventTapStatus = .stopped

    private let windowManager = WindowManager()
    private let eventTapManager = EventTapManager()
    private let snapPreviewOverlay = SnapPreviewOverlay()
    private var lastSnapAXPoint: CGPoint?
    private var permissionWaitTimer: Timer?

    init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: DefaultsKey.isEnabled) == nil {
            defaults.set(true, forKey: DefaultsKey.isEnabled)
        }
        if defaults.object(forKey: DefaultsKey.optionPassthrough) == nil {
            defaults.set(true, forKey: DefaultsKey.optionPassthrough)
        }
        if defaults.object(forKey: DefaultsKey.snapAreasEnabled) == nil {
            defaults.set(true, forKey: DefaultsKey.snapAreasEnabled)
        }

        self.isEnabled = defaults.bool(forKey: DefaultsKey.isEnabled)
        self.optionPassthrough = defaults.bool(forKey: DefaultsKey.optionPassthrough)
        self.snapAreasEnabled = defaults.bool(forKey: DefaultsKey.snapAreasEnabled)
        self.excludedBundleIDs = defaults.stringArray(forKey: DefaultsKey.excludedBundleIDs) ?? []
        self.launchAtLogin = SMAppService.mainApp.status == .enabled
        self.hasAccessibilityPermission = PermissionsManager.isAccessibilityGranted

        configureEventTap()
        registerHotkeys()
        bootstrapPermissionsAndTap()
    }

    deinit {
        permissionWaitTimer?.invalidate()
    }

    /// Applies a layout to the frontmost window.
    func applyLayout(_ layout: WindowLayout) {
        guard isEnabled, hasAccessibilityPermission else { return }
        windowManager.apply(layout, excludedBundleIDs: Set(excludedBundleIDs))
    }

    /// Re-checks Accessibility permission and starts the event tap if granted.
    func refreshPermissions() {
        let granted = PermissionsManager.isAccessibilityGranted
        hasAccessibilityPermission = granted
        if granted {
            permissionWaitTimer?.invalidate()
            permissionWaitTimer = nil
            syncActiveState()
        }
    }

    /// Manually restarts the event tap (e.g. after granting Input Monitoring or recovering from error).
    func restartEventTap() {
        eventTapManager.stop()
        syncActiveState()
    }

    /// Adds a bundle identifier to the exclude list if not already present.
    func addExcludedBundleID(_ bundleID: String) {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !excludedBundleIDs.contains(trimmed) else { return }
        excludedBundleIDs.append(trimmed)
        excludedBundleIDs.sort()
    }

    /// Removes bundle identifiers at the given offsets.
    func removeExcludedBundleIDs(at offsets: IndexSet) {
        for index in offsets.sorted(by: >) {
            excludedBundleIDs.remove(at: index)
        }
    }

    /// Resets all keyboard shortcuts to their built-in defaults.
    func resetShortcutsToDefaults() {
        let names = WindowLayout.allCases.map(\.shortcutName)
        KeyboardShortcuts.reset(names)
    }

    // MARK: - Private Setup

    private func configureEventTap() {
        eventTapManager.isEnabled = isEnabled
        eventTapManager.optionPassthrough = optionPassthrough
        eventTapManager.snapAreasEnabled = snapAreasEnabled
        eventTapManager.excludedBundleIDs = Set(excludedBundleIDs)

        eventTapManager.onStatusChange = { [weak self] status in
            self?.eventTapStatus = status
        }

        eventTapManager.onGreenButtonClick = { [weak self] buttonElement in
            guard let self, self.isEnabled else { return }
            if let window = self.windowManager.window(forElement: buttonElement) {
                self.windowManager.toggleMaximize(window: window)
            }
        }

        eventTapManager.onSnapPreview = { [weak self] layout, axPoint in
            guard let self, self.isEnabled, self.snapAreasEnabled else {
                self?.snapPreviewOverlay.hide()
                return
            }
            self.lastSnapAXPoint = axPoint
            guard let layout else {
                self.snapPreviewOverlay.hide()
                return
            }
            let screens = ScreenGeometry.currentScreenMetrics()
            guard let primaryHeight = screens.first?.frame.height,
                  let idx = ScreenGeometry.screenIndex(forAXPoint: axPoint, screens: screens)
            else {
                self.snapPreviewOverlay.hide()
                return
            }
            let visibleAX = ScreenGeometry.cocoaToAX(
                screens[idx].visibleFrame,
                primaryScreenHeight: primaryHeight
            )
            let targetAX = ScreenGeometry.frame(
                for: layout,
                inAXVisibleFrame: visibleAX,
                currentAXFrame: visibleAX
            )
            let targetCocoa = ScreenGeometry.axToCocoa(targetAX, primaryScreenHeight: primaryHeight)
            self.snapPreviewOverlay.show(cocoaRect: targetCocoa)
        }

        eventTapManager.onSnapCommit = { [weak self] window, layout, initialFrame in
            guard let self else { return }
            self.snapPreviewOverlay.hide()
            let snapPoint = self.lastSnapAXPoint
            self.lastSnapAXPoint = nil
            guard self.isEnabled, self.snapAreasEnabled,
                  let window, let layout
            else { return }
            self.windowManager.snap(
                layout,
                to: window,
                onScreenContainingAXPoint: snapPoint,
                initialFrame: initialFrame
            )
        }
    }

    private func registerHotkeys() {
        for layout in WindowLayout.allCases {
            KeyboardShortcuts.onKeyUp(for: layout.shortcutName) { [weak self] in
                self?.applyLayout(layout)
            }
        }
    }

    private func bootstrapPermissionsAndTap() {
        if hasAccessibilityPermission {
            syncActiveState()
            return
        }

        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: DefaultsKey.hasPromptedAccessibility) {
            defaults.set(true, forKey: DefaultsKey.hasPromptedAccessibility)
            PermissionsManager.promptAccessibilityIfNeeded()
        }

        // Only poll while waiting for the user to grant Accessibility on first run; stops immediately once granted.
        permissionWaitTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshPermissions()
            }
        }
    }

    private func syncActiveState() {
        eventTapManager.isEnabled = isEnabled
        let names = WindowLayout.allCases.map(\.shortcutName)

        if isEnabled && hasAccessibilityPermission {
            eventTapManager.start()
            KeyboardShortcuts.enable(names)
        } else {
            snapPreviewOverlay.hide()
            eventTapManager.stop()
            KeyboardShortcuts.disable(names)
        }
    }

    private func updateLoginItem(enabled: Bool) {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            }
        } catch {
            // Revert published state if SMAppService fails (e.g., unsigned dev build).
            let actual = SMAppService.mainApp.status == .enabled
            if launchAtLogin != actual {
                launchAtLogin = actual
            }
        }
    }
}

