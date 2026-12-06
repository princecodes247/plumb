import AppKit
import ApplicationServices
import CoreGraphics

/// Status of the global CGEventTap.
enum EventTapStatus: Equatable {
    case stopped
    case active
    case failedToCreate
    case reenabledAfterTimeout
}

/// Non-actor-isolated context referenced from the C `CGEventTapCallBack` on the main run loop.
private final class TapContext: @unchecked Sendable {
    let systemWideElement = AXUIElementCreateSystemWide()
    var machPort: CFMachPort?
    var isEnabled = true
    var optionPassthrough = true
    var snapAreasEnabled = true
    var excludedBundleIDs: Set<String> = []
    var swallowingClick = false

    // Drag-to-snap state (only active between leftMouseDown and leftMouseUp)
    private var dragStartPoint: CGPoint?
    private var dragStartElement: AXUIElement?
    private var hasCheckedDragTarget = false
    private var draggedWindow: AXUIElement?
    private var dragInitialFrame: CGRect?
    private var isDraggingWindow = false
    private var activeSnapLayout: WindowLayout?

    var onGreenButtonClick: ((AXUIElement) -> Void)?
    var onSnapPreview: ((WindowLayout?, CGPoint) -> Void)?
    var onSnapCommit: ((AXUIElement?, WindowLayout?, CGRect?) -> Void)?
    var onTapAutoReenabled: (() -> Void)?

    func handleEvent(
        proxy: CGEventTapProxy,
        type: CGEventType,
        event: CGEvent
    ) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port = machPort {
                CGEvent.tapEnable(tap: port, enable: true)
            }
            let callback = onTapAutoReenabled
            DispatchQueue.main.async {
                callback?()
            }
            return Unmanaged.passUnretained(event)
        }

        guard isEnabled else {
            swallowingClick = false
            resetDragState()
            return Unmanaged.passUnretained(event)
        }

        switch type {
        case .leftMouseDown:
            swallowingClick = false
            resetDragState()

            let hit = hitElement(at: event.location)
            let skipGreenButton = optionPassthrough && event.flags.contains(.maskAlternate)
            if !skipGreenButton,
               let element = hit,
               isFullScreenButton(element),
               !isOwnedByExcludedApp(element),
               !isWindowInNativeFullScreen(element) {
                swallowingClick = true
                return nil
            }

            if snapAreasEnabled {
                dragStartPoint = event.location
                dragStartElement = hit
            }
            return Unmanaged.passUnretained(event)

        case .leftMouseDragged:
            if snapAreasEnabled && !swallowingClick {
                handleMouseDragged(at: event.location)
            }
            return Unmanaged.passUnretained(event)

        case .leftMouseUp:
            if swallowingClick {
                swallowingClick = false
                if let button = fullScreenButton(at: event.location) {
                    let callback = onGreenButtonClick
                    DispatchQueue.main.async {
                        callback?(button)
                    }
                }
                return nil
            }

            if isDraggingWindow {
                let win = draggedWindow
                let layout = activeSnapLayout
                let initial = dragInitialFrame
                let callback = onSnapCommit
                resetDragState()
                // Brief delay lets WindowServer finalize the drag release before AX resize/move.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
                    callback?(win, layout, initial)
                }
            } else {
                resetDragState()
            }
            return Unmanaged.passUnretained(event)

        default:
            return Unmanaged.passUnretained(event)
        }
    }

    private func resetDragState() {
        dragStartPoint = nil
        dragStartElement = nil
        hasCheckedDragTarget = false
        draggedWindow = nil
        dragInitialFrame = nil
        isDraggingWindow = false
        activeSnapLayout = nil
    }

    private func handleMouseDragged(at location: CGPoint) {
        guard let startPoint = dragStartPoint else { return }

        let dx = location.x - startPoint.x
        let dy = location.y - startPoint.y

        if !hasCheckedDragTarget {
            guard hypot(dx, dy) >= 6 else { return }
            hasCheckedDragTarget = true

            let resolvedElement = dragStartElement ?? hitElement(at: startPoint)
            guard let element = resolvedElement,
                  !isOwnedByExcludedApp(element),
                  let win = owningWindow(for: element) ?? frontmostFocusedWindow(),
                  !isWindowElementInNativeFullScreen(win),
                  let frame = windowFrame(of: win) else {
                return
            }

            draggedWindow = win
            dragInitialFrame = frame
        }

        guard let win = draggedWindow, let initialFrame = dragInitialFrame else { return }

        if !isDraggingWindow {
            guard let origin = windowOrigin(of: win) else { return }
            if abs(origin.x - initialFrame.origin.x) > 1 || abs(origin.y - initialFrame.origin.y) > 1 {
                isDraggingWindow = true
            } else if hypot(dx, dy) > 40 {
                // Non-window drag (e.g., text selection); stop polling AXPosition for this drag.
                draggedWindow = nil
                return
            } else {
                return
            }
        }

        let screens = ScreenGeometry.currentScreenMetrics()
        let nextLayout: WindowLayout?
        if let primaryHeight = screens.first?.frame.height,
           let screenIdx = ScreenGeometry.screenIndex(forAXPoint: location, screens: screens) {
            let visibleAX = ScreenGeometry.cocoaToAX(
                screens[screenIdx].visibleFrame,
                primaryScreenHeight: primaryHeight
            )
            nextLayout = ScreenGeometry.snapLayout(forAXPoint: location, inAXVisibleFrame: visibleAX)
        } else {
            nextLayout = nil
        }

        if nextLayout != activeSnapLayout {
            activeSnapLayout = nextLayout
            let callback = onSnapPreview
            DispatchQueue.main.async {
                callback?(nextLayout, location)
            }
        }
    }

    private func frontmostFocusedWindow() -> AXUIElement? {
        guard let frontApp = NSWorkspace.shared.frontmostApplication else { return nil }
        if let bundleID = frontApp.bundleIdentifier, excludedBundleIDs.contains(bundleID) {
            return nil
        }
        let appEl = AXUIElementCreateApplication(frontApp.processIdentifier)
        var focused: CFTypeRef?
        if AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &focused) == .success,
           let winRef = focused {
            return unsafeBitCast(winRef, to: AXUIElement.self)
        }
        return nil
    }

    private func hitElement(at point: CGPoint) -> AXUIElement? {
        var hit: AXUIElement?
        let result = AXUIElementCopyElementAtPosition(
            systemWideElement,
            Float(point.x),
            Float(point.y),
            &hit
        )
        return result == .success ? hit : nil
    }

    private func isFullScreenButton(_ element: AXUIElement) -> Bool {
        var subroleValue: CFTypeRef?
        let subroleResult = AXUIElementCopyAttributeValue(
            element,
            kAXSubroleAttribute as CFString,
            &subroleValue
        )
        return subroleResult == .success && (subroleValue as? String) == kAXFullScreenButtonSubrole
    }

    private func owningWindow(for element: AXUIElement) -> AXUIElement? {
        var windowValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXWindowAttribute as CFString, &windowValue) == .success,
           let winRef = windowValue {
            return unsafeBitCast(winRef, to: AXUIElement.self)
        }

        var current: AXUIElement? = element
        for _ in 0..<8 {
            guard let node = current else { break }
            var roleValue: CFTypeRef?
            if AXUIElementCopyAttributeValue(node, kAXRoleAttribute as CFString, &roleValue) == .success,
               let role = roleValue as? String,
               role == kAXWindowRole {
                return node
            }
            var parentValue: CFTypeRef?
            if AXUIElementCopyAttributeValue(node, kAXParentAttribute as CFString, &parentValue) == .success,
               let parent = parentValue {
                current = unsafeBitCast(parent, to: AXUIElement.self)
            } else {
                current = nil
            }
        }
        return nil
    }

    private func windowOrigin(of window: AXUIElement) -> CGPoint? {
        var posValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posValue) == .success,
              let posRef = posValue
        else { return nil }
        var origin = CGPoint.zero
        guard AXValueGetValue(unsafeBitCast(posRef, to: AXValue.self), .cgPoint, &origin) else { return nil }
        return origin
    }

    private func windowFrame(of window: AXUIElement) -> CGRect? {
        guard let origin = windowOrigin(of: window) else { return nil }
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let sizeRef = sizeValue
        else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(unsafeBitCast(sizeRef, to: AXValue.self), .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private func isWindowElementInNativeFullScreen(_ window: AXUIElement) -> Bool {
        var fsValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &fsValue) == .success,
              let isFS = fsValue as? Bool
        else { return false }
        return isFS
    }

    private func fullScreenButton(at point: CGPoint) -> AXUIElement? {
        var hitElement: AXUIElement?
        let result = AXUIElementCopyElementAtPosition(
            systemWideElement,
            Float(point.x),
            Float(point.y),
            &hitElement
        )
        guard result == .success, let element = hitElement else { return nil }

        var subroleValue: CFTypeRef?
        let subroleResult = AXUIElementCopyAttributeValue(
            element,
            kAXSubroleAttribute as CFString,
            &subroleValue
        )
        guard subroleResult == .success,
              let subrole = subroleValue as? String,
              subrole == kAXFullScreenButtonSubrole
        else {
            return nil
        }
        return element
    }

    private func isOwnedByExcludedApp(_ element: AXUIElement) -> Bool {
        guard !excludedBundleIDs.isEmpty else { return false }
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        guard let bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier else {
            return false
        }
        return excludedBundleIDs.contains(bundleID)
    }

    private func isWindowInNativeFullScreen(_ button: AXUIElement) -> Bool {
        var windowValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(button, kAXWindowAttribute as CFString, &windowValue) == .success,
              let windowElement = windowValue
        else {
            return false
        }
        let window = unsafeBitCast(windowElement, to: AXUIElement.self)
        var fsValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &fsValue) == .success,
              let isFS = fsValue as? Bool
        else {
            return false
        }
        return isFS
    }
}

/// Manages the lifecycle of the CGEventTap that intercepts green titlebar button clicks.
final class EventTapManager {
    private let context = TapContext()
    private var runLoopSource: CFRunLoopSource?

    private(set) var status: EventTapStatus = .stopped {
        didSet { onStatusChange?(status) }
    }

    var onGreenButtonClick: ((AXUIElement) -> Void)? {
        get { context.onGreenButtonClick }
        set { context.onGreenButtonClick = newValue }
    }

    var onSnapPreview: ((WindowLayout?, CGPoint) -> Void)? {
        get { context.onSnapPreview }
        set { context.onSnapPreview = newValue }
    }

    var onSnapCommit: ((AXUIElement?, WindowLayout?, CGRect?) -> Void)? {
        get { context.onSnapCommit }
        set { context.onSnapCommit = newValue }
    }

    var onStatusChange: ((EventTapStatus) -> Void)?

    var isEnabled: Bool {
        get { context.isEnabled }
        set { context.isEnabled = newValue }
    }

    var optionPassthrough: Bool {
        get { context.optionPassthrough }
        set { context.optionPassthrough = newValue }
    }

    var snapAreasEnabled: Bool {
        get { context.snapAreasEnabled }
        set { context.snapAreasEnabled = newValue }
    }

    var excludedBundleIDs: Set<String> {
        get { context.excludedBundleIDs }
        set { context.excludedBundleIDs = newValue }
    }

    init() {
        context.onTapAutoReenabled = { [weak self] in
            self?.status = .reenabledAfterTimeout
        }
    }

    deinit {
        stop()
    }

    /// Starts the event tap if not already running. Returns true if active.
    @discardableResult
    func start() -> Bool {
        if context.machPort != nil {
            if let port = context.machPort {
                CGEvent.tapEnable(tap: port, enable: true)
                status = .active
            }
            return true
        }

        let mask: CGEventMask =
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.leftMouseUp.rawValue) |
            (1 << CGEventType.leftMouseDragged.rawValue)

        let userInfo = Unmanaged.passUnretained(context).toOpaque()

        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { proxy, type, event, refcon in
                guard let refcon else {
                    return Unmanaged.passUnretained(event)
                }
                let ctx = Unmanaged<TapContext>.fromOpaque(refcon).takeUnretainedValue()
                return ctx.handleEvent(proxy: proxy, type: type, event: event)
            },
            userInfo: userInfo
        ) else {
            status = .failedToCreate
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)

        context.machPort = port
        runLoopSource = source
        status = .active
        return true
    }

    /// Stops and tears down the event tap.
    func stop() {
        if let port = context.machPort {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        context.machPort = nil
        runLoopSource = nil
        context.swallowingClick = false
        status = .stopped
    }
}

