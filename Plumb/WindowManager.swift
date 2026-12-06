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

/// Manages window frame inspection, resizing, maximize/restore state, and layout application via Accessibility.
final class WindowManager {
    /// Pre-maximize frames keyed by window identity.
    private var savedFrames: [WindowKey: CGRect] = [:]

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

    /// Toggles maximize/restore for the given window, remembering its pre-maximize frame.
    func toggleMaximize(window: AXUIElement) {
        guard !isNativeFullScreen(window),
              let currentFrame = frame(of: window)
        else { return }

        let screens = ScreenGeometry.currentScreenMetrics()
        guard let primaryHeight = screens.first?.frame.height,
              let screenIdx = ScreenGeometry.targetScreenIndex(forAXWindowFrame: currentFrame, screens: screens)
        else { return }

        let visibleAX = ScreenGeometry.cocoaToAX(screens[screenIdx].visibleFrame, primaryScreenHeight: primaryHeight)
        let key = WindowKey(window: window)

        if ScreenGeometry.isApproximatelyEqual(currentFrame, visibleAX, tolerance: 24) {
            if let saved = savedFrames.removeValue(forKey: key) {
                setFrame(saved, on: window)
            } else {
                // Window was already maximized before Plumb saw it; restore to a comfortable centered frame.
                let restoreWidth = round(visibleAX.width * 0.72)
                let restoreHeight = round(visibleAX.height * 0.78)
                let restoreRect = CGRect(
                    x: visibleAX.origin.x + floor((visibleAX.width - restoreWidth) / 2),
                    y: visibleAX.origin.y + floor((visibleAX.height - restoreHeight) / 2),
                    width: restoreWidth,
                    height: restoreHeight
                )
                setFrame(restoreRect, on: window)
            }
        } else {
            savedFrames[key] = currentFrame
            setFrame(visibleAX, on: window)
        }
    }

    /// Applies a layout to the frontmost window, respecting the excluded apps list.
    func apply(_ layout: WindowLayout, excludedBundleIDs: Set<String>) {
        guard let window = focusedWindow(excludedBundleIDs: excludedBundleIDs) else { return }

        if layout == .maximize {
            toggleMaximize(window: window)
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

        if layout == .nextDisplay {
            guard screens.count > 1 else { return }
            let nextIdx = (currentIdx + 1) % screens.count
            let nextVisibleAX = ScreenGeometry.cocoaToAX(
                screens[nextIdx].visibleFrame,
                primaryScreenHeight: primaryHeight
            )
            let targetFrame = ScreenGeometry.frameForNextDisplay(
                currentAXFrame: currentFrame,
                sourceAXVisible: currentVisibleAX,
                targetAXVisible: nextVisibleAX
            )
            setFrame(targetFrame, on: window)
            return
        }

        let targetFrame = ScreenGeometry.frame(
            for: layout,
            inAXVisibleFrame: currentVisibleAX,
            currentAXFrame: currentFrame
        )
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

