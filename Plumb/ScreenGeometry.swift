import AppKit
import CoreGraphics

/// Supported window arrangement layouts.
enum WindowLayout: String, CaseIterable, Identifiable {
    case maximize
    case restore
    case leftHalf
    case rightHalf
    case topHalf
    case bottomHalf
    case leftThird
    case centerThird
    case rightThird
    case firstTwoThirds
    case lastTwoThirds
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
    case center
    case nextDisplay

    var id: String { rawValue }

    var title: String {
        switch self {
        case .maximize: return "Maximize / Restore"
        case .restore: return "Restore Previous Frame"
        case .leftHalf: return "Left Half"
        case .rightHalf: return "Right Half"
        case .topHalf: return "Top Half"
        case .bottomHalf: return "Bottom Half"
        case .leftThird: return "Left Third"
        case .centerThird: return "Center Third"
        case .rightThird: return "Right Third"
        case .firstTwoThirds: return "First Two Thirds"
        case .lastTwoThirds: return "Last Two Thirds"
        case .topLeft: return "Top Left Quarter"
        case .topRight: return "Top Right Quarter"
        case .bottomLeft: return "Bottom Left Quarter"
        case .bottomRight: return "Bottom Right Quarter"
        case .center: return "Center"
        case .nextDisplay: return "Move to Next Display"
        }
    }
}

/// Screen descriptor decoupling pure geometry math from live `NSScreen` instances for testability.
struct ScreenMetrics: Equatable {
    /// Full screen frame in Cocoa coordinates (bottom-left origin).
    let frame: CGRect
    /// Visible screen frame (excluding menu bar & Dock) in Cocoa coordinates (bottom-left origin).
    let visibleFrame: CGRect
}

/// Pure coordinate conversion and window layout geometry in Accessibility (top-left) coordinates.
enum ScreenGeometry {
    /// Converts a rectangle from Cocoa bottom-left coordinates to Accessibility top-left coordinates.
    /// - Parameters:
    ///   - rect: Rectangle in Cocoa coordinates.
    ///   - primaryScreenHeight: Height of the primary display (`NSScreen.screens.first?.frame.height`).
    static func cocoaToAX(_ rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryScreenHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    /// Converts a rectangle from Accessibility top-left coordinates to Cocoa bottom-left coordinates.
    static func axToCocoa(_ rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryScreenHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    /// Converts a point from Accessibility top-left coordinates to Cocoa bottom-left coordinates.
    static func axPointToCocoa(_ point: CGPoint, primaryScreenHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryScreenHeight - point.y)
    }

    /// Returns the index of the screen containing the window's center, or the screen with the largest
    /// intersection area if the center lies outside all screens.
    static func targetScreenIndex(forAXWindowFrame axFrame: CGRect, screens: [ScreenMetrics]) -> Int? {
        guard let primaryHeight = screens.first?.frame.height else { return nil }

        let centerAX = CGPoint(x: axFrame.midX, y: axFrame.midY)
        let centerCocoa = axPointToCocoa(centerAX, primaryScreenHeight: primaryHeight)

        if let containingIndex = screens.firstIndex(where: { $0.frame.contains(centerCocoa) }) {
            return containingIndex
        }

        let cocoaFrame = axToCocoa(axFrame, primaryScreenHeight: primaryHeight)
        var bestIndex = 0
        var bestArea: CGFloat = -1
        for (index, screen) in screens.enumerated() {
            let intersection = screen.frame.intersection(cocoaFrame)
            let area = intersection.isNull ? 0 : intersection.width * intersection.height
            if area > bestArea {
                bestArea = area
                bestIndex = index
            }
        }
        return bestIndex
    }

    /// Computes the target AX-coordinate frame for a layout within the given AX visible frame.
    static func frame(
        for layout: WindowLayout,
        inAXVisibleFrame visible: CGRect,
        currentAXFrame: CGRect
    ) -> CGRect {
        let w = visible.width
        let h = visible.height
        let x = visible.origin.x
        let y = visible.origin.y

        switch layout {
        case .maximize:
            return visible
        case .leftHalf:
            return CGRect(x: x, y: y, width: floor(w / 2), height: h)
        case .rightHalf:
            let halfW = floor(w / 2)
            return CGRect(x: x + halfW, y: y, width: w - halfW, height: h)
        case .topHalf:
            return CGRect(x: x, y: y, width: w, height: floor(h / 2))
        case .bottomHalf:
            let halfH = floor(h / 2)
            return CGRect(x: x, y: y + halfH, width: w, height: h - halfH)
        case .leftThird:
            return CGRect(x: x, y: y, width: floor(w / 3), height: h)
        case .centerThird:
            let thirdW = floor(w / 3)
            return CGRect(x: x + thirdW, y: y, width: thirdW, height: h)
        case .rightThird:
            let twoThirdsW = floor(w * 2 / 3)
            return CGRect(x: x + twoThirdsW, y: y, width: w - twoThirdsW, height: h)
        case .firstTwoThirds:
            return CGRect(x: x, y: y, width: floor(w * 2 / 3), height: h)
        case .lastTwoThirds:
            let thirdW = floor(w / 3)
            return CGRect(x: x + thirdW, y: y, width: w - thirdW, height: h)
        case .topLeft:
            return CGRect(x: x, y: y, width: floor(w / 2), height: floor(h / 2))
        case .topRight:
            let halfW = floor(w / 2)
            return CGRect(x: x + halfW, y: y, width: w - halfW, height: floor(h / 2))
        case .bottomLeft:
            let halfH = floor(h / 2)
            return CGRect(x: x, y: y + halfH, width: floor(w / 2), height: h - halfH)
        case .bottomRight:
            let halfW = floor(w / 2)
            let halfH = floor(h / 2)
            return CGRect(x: x + halfW, y: y + halfH, width: w - halfW, height: h - halfH)
        case .center:
            let targetW = min(currentAXFrame.width, w)
            let targetH = min(currentAXFrame.height, h)
            return CGRect(
                x: x + floor((w - targetW) / 2),
                y: y + floor((h - targetH) / 2),
                width: targetW,
                height: targetH
            )
        case .nextDisplay, .restore:
            // Handled at the WindowManager / multi-screen level; fallback centers on the provided visible frame.
            return frame(for: .center, inAXVisibleFrame: visible, currentAXFrame: currentAXFrame)
        }
    }

    /// Computes a frame on `targetVisible` when moving a window from `sourceVisible`.
    /// Preserves maximized state if the window fills `sourceVisible`, otherwise clamps size and centers or preserves relative origin.
    static func frameForNextDisplay(
        currentAXFrame: CGRect,
        sourceAXVisible: CGRect,
        targetAXVisible: CGRect
    ) -> CGRect {
        if isApproximatelyEqual(currentAXFrame, sourceAXVisible, tolerance: 24) {
            return targetAXVisible
        }
        let targetW = min(currentAXFrame.width, targetAXVisible.width)
        let targetH = min(currentAXFrame.height, targetAXVisible.height)

        let relX = sourceAXVisible.width > 0
            ? (currentAXFrame.origin.x - sourceAXVisible.origin.x) / sourceAXVisible.width
            : 0
        let relY = sourceAXVisible.height > 0
            ? (currentAXFrame.origin.y - sourceAXVisible.origin.y) / sourceAXVisible.height
            : 0

        let proposedX = targetAXVisible.origin.x + round(relX * targetAXVisible.width)
        let proposedY = targetAXVisible.origin.y + round(relY * targetAXVisible.height)

        let clampedX = min(max(proposedX, targetAXVisible.origin.x), targetAXVisible.maxX - targetW)
        let clampedY = min(max(proposedY, targetAXVisible.origin.y), targetAXVisible.maxY - targetH)

        return CGRect(x: clampedX, y: clampedY, width: targetW, height: targetH)
    }

    /// Checks whether two frames match within a point tolerance (handles terminal cell-snapping, rounding, etc.).
    static func isApproximatelyEqual(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 20) -> Bool {
        abs(a.origin.x - b.origin.x) <= tolerance &&
        abs(a.origin.y - b.origin.y) <= tolerance &&
        abs(a.size.width - b.size.width) <= tolerance &&
        abs(a.size.height - b.size.height) <= tolerance
    }

    /// Returns the index of the screen containing the given AX point (inclusive of screen edges).
    static func screenIndex(forAXPoint axPoint: CGPoint, screens: [ScreenMetrics]) -> Int? {
        guard let primaryHeight = screens.first?.frame.height else { return nil }
        let cocoaPoint = axPointToCocoa(axPoint, primaryScreenHeight: primaryHeight)

        if let exact = screens.firstIndex(where: {
            cocoaPoint.x >= $0.frame.minX &&
            cocoaPoint.x <= $0.frame.maxX &&
            cocoaPoint.y >= $0.frame.minY &&
            cocoaPoint.y <= $0.frame.maxY
        }) {
            return exact
        }

        // Fallback to the screen with the closest frame center/edge.
        return screens.enumerated().min(by: { lhs, rhs in
            squaredDistance(from: cocoaPoint, to: lhs.element.frame) <
            squaredDistance(from: cocoaPoint, to: rhs.element.frame)
        })?.offset
    }

    private static func squaredDistance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return dx * dx + dy * dy
    }

    /// Determines the snap layout for a cursor position (in AX coordinates) near the edges/corners of a screen's AX visible frame.
    static func snapLayout(forAXPoint point: CGPoint, inAXVisibleFrame visible: CGRect) -> WindowLayout? {
        let edgeInset: CGFloat = 18
        let cornerSpan: CGFloat = 72

        let nearLeft = point.x <= visible.minX + edgeInset
        let nearRight = point.x >= visible.maxX - edgeInset
        let nearTop = point.y <= visible.minY + edgeInset
        let nearBottom = point.y >= visible.maxY - edgeInset

        if nearLeft {
            if point.y <= visible.minY + cornerSpan { return .topLeft }
            if point.y >= visible.maxY - cornerSpan { return .bottomLeft }
            return .leftHalf
        }

        if nearRight {
            if point.y <= visible.minY + cornerSpan { return .topRight }
            if point.y >= visible.maxY - cornerSpan { return .bottomRight }
            return .rightHalf
        }

        if nearTop {
            if point.x <= visible.minX + cornerSpan { return .topLeft }
            if point.x >= visible.maxX - cornerSpan { return .topRight }
            return .maximize
        }

        if nearBottom {
            if point.x <= visible.minX + cornerSpan { return .bottomLeft }
            if point.x >= visible.maxX - cornerSpan { return .bottomRight }
            return .bottomHalf
        }

        return nil
    }

    /// Convenience helper converting live `NSScreen.screens` to `ScreenMetrics`.
    static func currentScreenMetrics() -> [ScreenMetrics] {
        NSScreen.screens.map { ScreenMetrics(frame: $0.frame, visibleFrame: $0.visibleFrame) }
    }
}

