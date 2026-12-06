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
        static let shortcutProfiles = "plumb.shortcutProfiles"
        static let activeProfileID = "plumb.activeProfileID"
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
    @Published var shortcutProfiles: [ShortcutProfile]
    @Published var activeProfileID: UUID

    private let windowManager = WindowManager()
    private let eventTapManager = EventTapManager()
    private let snapPreviewOverlay = SnapPreviewOverlay()
    private var lastSnapAXPoint: CGPoint?
    private var permissionWaitTimer: Timer?
    private var shortcutObserver: NSObjectProtocol?
    private var isApplyingProfile = false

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

        let loadedProfiles: [ShortcutProfile]
        if let data = defaults.data(forKey: DefaultsKey.shortcutProfiles),
           let decoded = try? JSONDecoder().decode([ShortcutProfile].self, from: data),
           !decoded.isEmpty {
            loadedProfiles = decoded
        } else {
            var defaultProf = ShortcutProfile.defaultProfile
            let existing = ShortcutProfile.captureCurrentBindings()
            if !existing.isEmpty {
                defaultProf.bindings = existing
            }
            loadedProfiles = [defaultProf, .rectanglePreset]
        }
        self.shortcutProfiles = loadedProfiles

        if let idString = defaults.string(forKey: DefaultsKey.activeProfileID),
           let uuid = UUID(uuidString: idString),
           loadedProfiles.contains(where: { $0.id == uuid }) {
            self.activeProfileID = uuid
        } else {
            self.activeProfileID = loadedProfiles[0].id
        }

        persistProfiles()
        configureEventTap()
        registerHotkeys()
        observeShortcutChanges()
        bootstrapPermissionsAndTap()
    }

    deinit {
        permissionWaitTimer?.invalidate()
        if let shortcutObserver {
            NotificationCenter.default.removeObserver(shortcutObserver)
        }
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

    /// Resets all keyboard shortcuts to their built-in defaults and updates the active profile.
    func resetShortcutsToDefaults() {
        isApplyingProfile = true
        let names = WindowLayout.allCases.map(\.shortcutName)
        KeyboardShortcuts.reset(names)
        isApplyingProfile = false
        syncActiveProfileFromCurrentShortcuts()
    }

    // MARK: - Shortcut Profiles & Import/Export

    var activeProfile: ShortcutProfile? {
        shortcutProfiles.first { $0.id == activeProfileID }
    }

    func selectProfile(_ id: UUID) {
        guard let profile = shortcutProfiles.first(where: { $0.id == id }) else { return }
        activeProfileID = id
        UserDefaults.standard.set(id.uuidString, forKey: DefaultsKey.activeProfileID)
        applyProfileToKeyboardShortcuts(profile)
    }

    func createProfile(name: String, copyCurrent: Bool) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let bindings = copyCurrent
            ? ShortcutProfile.captureCurrentBindings()
            : ShortcutProfile.defaultProfile.bindings
        let profile = ShortcutProfile(name: trimmed, bindings: bindings)
        shortcutProfiles.append(profile)
        persistProfiles()
        selectProfile(profile.id)
    }

    func deleteActiveProfile() {
        guard shortcutProfiles.count > 1,
              let idx = shortcutProfiles.firstIndex(where: { $0.id == activeProfileID })
        else { return }
        shortcutProfiles.remove(at: idx)
        let fallback = shortcutProfiles[max(0, idx - 1)]
        persistProfiles()
        selectProfile(fallback.id)
    }

    @discardableResult
    func importFromInstalledRectangle() -> Int? {
        guard let bindings = RectangleImporter.importFromInstalledPreferences() else {
            return nil
        }
        activateImportedProfile(name: "Rectangle (Imported)", bindings: bindings)
        return bindings.count
    }

    @discardableResult
    func importFromRectangleJSON(url: URL) -> Int? {
        guard let data = try? Data(contentsOf: url),
              let bindings = RectangleImporter.importFromJSONData(data)
        else { return nil }
        activateImportedProfile(name: "Rectangle (Imported)", bindings: bindings)
        return bindings.count
    }

    @discardableResult
    func importPlumbProfile(url: URL) -> String? {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(ShortcutProfile.self, from: data)
        else { return nil }
        let profile = ShortcutProfile(name: decoded.name, bindings: decoded.bindings)
        shortcutProfiles.append(profile)
        persistProfiles()
        selectProfile(profile.id)
        return profile.name
    }

    func exportActiveProfile(to url: URL) throws {
        guard let profile = activeProfile else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(profile)
        try data.write(to: url, options: .atomic)
    }

    private func activateImportedProfile(name: String, bindings: [String: ShortcutBinding]) {
        if let existingIdx = shortcutProfiles.firstIndex(where: { $0.name == name }) {
            shortcutProfiles[existingIdx].bindings = bindings
            persistProfiles()
            selectProfile(shortcutProfiles[existingIdx].id)
        } else {
            let profile = ShortcutProfile(name: name, bindings: bindings)
            shortcutProfiles.append(profile)
            persistProfiles()
            selectProfile(profile.id)
        }
    }

    private func applyProfileToKeyboardShortcuts(_ profile: ShortcutProfile) {
        isApplyingProfile = true
        defer { isApplyingProfile = false }

        for layout in WindowLayout.allCases {
            if let binding = profile.bindings[layout.rawValue] {
                KeyboardShortcuts.setShortcut(binding.shortcut, for: layout.shortcutName)
            } else {
                KeyboardShortcuts.setShortcut(nil, for: layout.shortcutName)
            }
        }
    }

    private func observeShortcutChanges() {
        shortcutObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("KeyboardShortcuts_shortcutByNameDidChange"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.syncActiveProfileFromCurrentShortcuts()
            }
        }
    }

    private func syncActiveProfileFromCurrentShortcuts() {
        guard !isApplyingProfile,
              let idx = shortcutProfiles.firstIndex(where: { $0.id == activeProfileID })
        else { return }
        shortcutProfiles[idx].bindings = ShortcutProfile.captureCurrentBindings()
        persistProfiles()
    }

    private func persistProfiles() {
        if let data = try? JSONEncoder().encode(shortcutProfiles) {
            UserDefaults.standard.set(data, forKey: DefaultsKey.shortcutProfiles)
        }
        UserDefaults.standard.set(activeProfileID.uuidString, forKey: DefaultsKey.activeProfileID)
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

