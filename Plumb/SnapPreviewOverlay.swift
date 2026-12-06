import AppKit

/// Lightweight, click-through translucent overlay showing the target snap area while dragging a window.
final class SnapPreviewOverlay {
    private let window: NSWindow
    private let previewView: NSView

    init() {
        let win = NSWindow(
            contentRect: .zero,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = false
        win.ignoresMouseEvents = true
        win.level = .floating
        win.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        win.isReleasedWhenClosed = false

        let view = NSView()
        view.wantsLayer = true
        view.layer?.cornerRadius = 10
        view.layer?.borderWidth = 2
        view.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
        view.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.6).cgColor
        win.contentView = view

        self.window = win
        self.previewView = view
    }

    /// Shows or updates the preview overlay at the given Cocoa-coordinate rectangle.
    func show(cocoaRect: CGRect) {
        let insetRect = cocoaRect.insetBy(dx: 4, dy: 4)
        guard insetRect.width > 0, insetRect.height > 0 else {
            hide()
            return
        }

        // Refresh accent colors in case system appearance or accent changed.
        previewView.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
        previewView.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.6).cgColor

        if !window.isVisible {
            window.setFrame(insetRect, display: true)
            window.alphaValue = 0
            window.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                window.animator().alphaValue = 1
            }
        } else if window.frame != insetRect {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.10
                window.animator().setFrame(insetRect, display: true)
            }
        }
    }

    /// Hides the preview overlay.
    func hide() {
        guard window.isVisible else { return }
        window.orderOut(nil)
    }
}

