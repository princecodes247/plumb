import AppKit
import ApplicationServices

/// Stable in-memory key identifying a window across toggle cycles.
struct WindowKey: Hashable {
    let pid: pid_t
    let elementHash: CFHashCode

    init(window: AXUIElement) {
        var pid: pid_t = 0
        AXUIElementGetPid(window, &pid)
        self.pid = pid
        self.elementHash = CFHash(window)
    }
}

/// Tracks a window's pre-layout frame and the most recent frame Plumb applied to it.
private struct SavedWindowState {
    let originalFrame: CGRect
    var lastAppliedFrame: CGRect
}

/// Manages window frame inspection, resizing, maximize/restore state, and layout application via Accessibility.
final class WindowManager {
    /// Pre-layout window states keyed by window identity.
    private var savedStates: [WindowKey: SavedWindowState] = [:]

    /// Returns true if the bundle identifier is in the excluded list.
    private func isExcluded(pid: pid_t, excludedBundleIDs: Set<String>) -> Bool {
        guard !excludedBundleIDs.isEmpty,
              let bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        else {
            return false
        }
        return excludedBundleIDs.contains(bundleID)
    }

    /// Resolves the frontmost application's focused (or main) window, unless the app is excluded.
    func focusedWindow(excludedBundleIDs: Set<String>) -> AXUIElement? {
        guard let frontApp = NSWorkspace.shared.frontmostApplication else { return nil }
        if isExcluded(pid: frontApp.processIdentifier, excludedBundleIDs: excludedBundleIDs) {
            return nil
        }

        let appElement = AXUIElementCreateApplication(frontApp.processIdentifier)
        if let focused: AXUIElement = copyAttribute(kAXFocusedWindowAttribute, from: appElement) {
            return focused
        }
        if let main: AXUIElement = copyAttribute(kAXMainWindowAttribute, from: appElement) {
            return main
        }
        return nil
    }

    /// Resolves the owning window for an Accessibility element (e.g., an `AXFullScreenButton`).
    func window(forElement element: AXUIElement) -> AXUIElement? {
        if let win: AXUIElement = copyAttribute(kAXWindowAttribute, from: element) {
            return win
        }

        // Fallback: walk up parent chain looking for AXWindow role.
        var current: AXUIElement? = element
        for _ in 0..<8 {
            guard let node = current else { break }
            if let role: String = copyAttribute(kAXRoleAttribute, from: node),
               role == kAXWindowRole {
                return node
            }
            current = copyAttribute(kAXParentAttribute, from: node)
        }
        return nil
    }

    /// Toggles maximize/restore for the given window, remembering its pre-layout frame.
    func toggleMaximize(window: AXUIElement) {
        apply(.maximize, to: window)
    }

    /// Restores a window to its saved pre-layout frame, if available.
    func restore(window: AXUIElement) {
        guard !isNativeFullScreen(window) else { return }
        let key = WindowKey(window: window)
        if let saved = savedStates.removeValue(forKey: key) {
            setFrame(saved.originalFrame, on: window)
        }
    }

    /// Snaps a dragged window to `layout` on the display containing `axPoint`, preserving `initialFrame` for restore.
    func snap(
        _ layout: WindowLayout,
        to window: AXUIElement,
        onScreenContainingAXPoint axPoint: CGPoint? = nil,
        initialFrame: CGRect? = nil
    ) {
        guard !isNativeFullScreen(window),
              let currentFrame = frame(of: window)
        else { return }

        let screens = ScreenGeometry.currentScreenMetrics()
        guard let primaryHeight = screens.first?.frame.height else { return }

        let screenIdx: Int?
        if let axPoint {
            screenIdx = ScreenGeometry.screenIndex(forAXPoint: axPoint, screens: screens)
                ?? ScreenGeometry.targetScreenIndex(forAXWindowFrame: currentFrame, screens: screens)
        } else {
            screenIdx = ScreenGeometry.targetScreenIndex(forAXWindowFrame: currentFrame, screens: screens)
        }
        guard let idx = screenIdx else { return }

        let visibleAX = ScreenGeometry.cocoaToAX(screens[idx].visibleFrame, primaryScreenHeight: primaryHeight)
        let targetFrame = ScreenGeometry.frame(
            for: layout,
            inAXVisibleFrame: visibleAX,
            currentAXFrame: initialFrame ?? currentFrame
        )

        let key = WindowKey(window: window)
        let original = initialFrame ?? savedStates[key]?.originalFrame ?? currentFrame
        savedStates[key] = SavedWindowState(originalFrame: original, lastAppliedFrame: targetFrame)
        setFrame(targetFrame, on: window)
    }

    /// Applies a layout to the frontmost window, respecting the excluded apps list.
    func apply(_ layout: WindowLayout, excludedBundleIDs: Set<String>) {
        guard let window = focusedWindow(excludedBundleIDs: excludedBundleIDs) else { return }
        apply(layout, to: window)
    }

    /// Applies a layout (or restore) to a specific window, saving/restoring its original frame across any alignment.
    private func apply(_ layout: WindowLayout, to window: AXUIElement) {
        if layout == .restore {
            restore(window: window)
            return
        }

        guard !isNativeFullScreen(window),
              let currentFrame = frame(of: window)
        else { return }

        let screens = ScreenGeometry.currentScreenMetrics()
        guard let primaryHeight = screens.first?.frame.height,
              let currentIdx = ScreenGeometry.targetScreenIndex(forAXWindowFrame: currentFrame, screens: screens)
        else { return }

        let currentVisibleAX = ScreenGeometry.cocoaToAX(
            screens[currentIdx].visibleFrame,
            primaryScreenHeight: primaryHeight
        )

        let targetFrame: CGRect
        if layout == .nextDisplay {
            guard screens.count > 1 else { return }
            let nextIdx = (currentIdx + 1) % screens.count
            let nextVisibleAX = ScreenGeometry.cocoaToAX(
                screens[nextIdx].visibleFrame,
                primaryScreenHeight: primaryHeight
            )
            targetFrame = ScreenGeometry.frameForNextDisplay(
                currentAXFrame: currentFrame,
                sourceAXVisible: currentVisibleAX,
                targetAXVisible: nextVisibleAX
            )
        } else {
            targetFrame = ScreenGeometry.frame(
                for: layout,
                inAXVisibleFrame: currentVisibleAX,
                currentAXFrame: currentFrame
            )
        }

        let key = WindowKey(window: window)
        let existing = savedStates[key]

        // Repeating the same layout toggles back to the original pre-layout frame.
        if ScreenGeometry.isApproximatelyEqual(currentFrame, targetFrame, tolerance: 24) {
            if let saved = savedStates.removeValue(forKey: key) {
                setFrame(saved.originalFrame, on: window)
            } else if layout == .maximize {
                // Window was already maximized before Plumb saw it; restore to a comfortable centered frame.
                let restoreWidth = round(currentVisibleAX.width * 0.72)
                let restoreHeight = round(currentVisibleAX.height * 0.78)
                let restoreRect = CGRect(
                    x: currentVisibleAX.origin.x + floor((currentVisibleAX.width - restoreWidth) / 2),
                    y: currentVisibleAX.origin.y + floor((currentVisibleAX.height - restoreHeight) / 2),
                    width: restoreWidth,
                    height: restoreHeight
                )
                setFrame(restoreRect, on: window)
            }
            return
        }

        // Preserve originalFrame when chaining layouts; capture currentFrame if unarranged or manually moved.
        if let existing,
           ScreenGeometry.isApproximatelyEqual(currentFrame, existing.lastAppliedFrame, tolerance: 24) {
            savedStates[key] = SavedWindowState(originalFrame: existing.originalFrame, lastAppliedFrame: targetFrame)
        } else {
            savedStates[key] = SavedWindowState(originalFrame: currentFrame, lastAppliedFrame: targetFrame)
        }

        setFrame(targetFrame, on: window)
    }

    /// Reads the current AX frame (`AXPosition` + `AXSize`) of a window.
    func frame(of window: AXUIElement) -> CGRect? {
        guard let posValue: AXValue = copyAttribute(kAXPositionAttribute, from: window),
              let sizeValue: AXValue = copyAttribute(kAXSizeAttribute, from: window)
        else { return nil }

        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posValue, .cgPoint, &origin),
              AXValueGetValue(sizeValue, .cgSize, &size)
        else { return nil }

        return CGRect(origin: origin, size: size)
    }

    /// Sets the window frame using `AXSize -> AXPosition -> AXSize` to avoid clamping across displays.
    func setFrame(_ rect: CGRect, on window: AXUIElement) {
        var size = rect.size
        var origin = rect.origin

        guard let sizeVal1 = AXValueCreate(.cgSize, &size),
              let posVal = AXValueCreate(.cgPoint, &origin),
              let sizeVal2 = AXValueCreate(.cgSize, &size)
        else { return }

        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeVal1)
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posVal)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeVal2)
    }

    /// Returns true if the window is currently in native macOS fullscreen mode.
    private func isNativeFullScreen(_ window: AXUIElement) -> Bool {
        let fullScreenAttr = "AXFullScreen" as CFString
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(window, fullScreenAttr, &value)
        guard result == .success, let boolValue = value as? Bool else {
            return false
        }
        return boolValue
    }

    private func copyAttribute<T>(_ attribute: String, from element: AXUIElement) -> T? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard status == .success, let typed = value as? T else {
            return nil
        }
        return typed
    }
}

