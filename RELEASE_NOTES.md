# Plumb v0.0.1

A lightweight, native macOS menu-bar utility that makes the green titlebar button **maximize and restore** windows within the screen's visible area instead of entering fullscreen—alongside global window shortcuts and drag-to-snap areas.

## Highlights

- **Green-Button Maximize / Restore**: Click any window's green titlebar button to toggle between its original frame and the display's visible area.
- **Option-Click Passthrough**: Hold `⌥` (Option) while clicking the green button to enter native macOS fullscreen.
- **Restore from Any Layout**: Plumb remembers each window's original unarranged frame across shortcuts and snap areas—repeat a layout shortcut or press **Restore Previous Frame** (`⌃⌥Delete`) to return to it.
- **Global Shortcuts & Recorder UI**: Configurable shortcuts for maximize, restore, halves, thirds, two-thirds, quarters, center, and moving windows to the next display.
- **Snap Areas**: Drag a window to any screen edge or corner with a translucent preview overlay to snap into halves, quarters, or maximize.
- **Per-App Exclude List**: Ignore green-button clicks, shortcuts, and snap areas for selected apps.
- **Lightweight & Native**: Menu-bar-only (`LSUIElement`), launch-at-login support, Hardened Runtime enabled, and ~0% idle CPU.

## Installation

1. Download `Plumb-v0.0.1.dmg` from the assets below.
2. Open the DMG and drag **Plumb.app** into **Applications**.
3. Launch **Plumb** and grant **Accessibility** permission in **System Settings → Privacy & Security → Accessibility**.

> **Note on Gatekeeper (if unnotarized):** If macOS warns that the app cannot be verified, right-click **Plumb.app** → **Open** (or allow it in **System Settings → Privacy & Security**).

## Default Shortcuts

| Action | Shortcut |
| --- | --- |
| Maximize / Restore | `⌃ ⌥ Return` |
| Restore Previous Frame | `⌃ ⌥ Delete` |
| Left / Right / Top / Bottom Half | `⌃ ⌥ ← / → / ↑ / ↓` |
| Center | `⌃ ⌥ C` |
| Move to Next Display | `⌃ ⌥ ⌘ →` |
| Thirds & Quarters | Configurable in **Settings → Shortcuts** |

## Requirements

- macOS 13.0 (Ventura) or later (Apple Silicon & Intel)

