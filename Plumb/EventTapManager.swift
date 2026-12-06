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
    var excludedBundleIDs: Set<String> = []
    var swallowingClick = false

    var onGreenButtonClick: ((AXUIElement) -> Void)?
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
            return Unmanaged.passUnretained(event)
        }

        switch type {
        case .leftMouseDown:
            swallowingClick = false
            if optionPassthrough && event.flags.contains(.maskAlternate) {
                return Unmanaged.passUnretained(event)
            }

            guard let button = fullScreenButton(at: event.location),
                  !isOwnedByExcludedApp(button),
                  !isWindowInNativeFullScreen(button)
            else {
                return Unmanaged.passUnretained(event)
            }

            swallowingClick = true
            return nil

        case .leftMouseUp:
            guard swallowingClick else {
                return Unmanaged.passUnretained(event)
            }
            swallowingClick = false

            if let button = fullScreenButton(at: event.location) {
                let callback = onGreenButtonClick
                DispatchQueue.main.async {
                    callback?(button)
                }
            }
            return nil

        default:
            return Unmanaged.passUnretained(event)
        }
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

    var onStatusChange: ((EventTapStatus) -> Void)?

    var isEnabled: Bool {
        get { context.isEnabled }
        set { context.isEnabled = newValue }
    }

    var optionPassthrough: Bool {
        get { context.optionPassthrough }
        set { context.optionPassthrough = newValue }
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
            (1 << CGEventType.leftMouseUp.rawValue)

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

