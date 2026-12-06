<p align="center">
  <img src="icon.svg" width="96" height="96" alt="Plumb icon" />
</p>

# Plumb

A lightweight native macOS menu-bar utility that makes the green titlebar button **maximize and restore** windows within the screen's visible area (instead of entering macOS fullscreen), alongside global keyboard shortcuts for window arrangement.

## Features

- **Green-button maximize / restore**: Click the green titlebar button to toggle between your window's original frame and the screen's visible area.
- **Option-click passthrough**: Hold `⌥` (Option) while clicking the green button to enter native macOS fullscreen.
- **Restore from any layout**: Plumb remembers each window's original unarranged frame across layouts—repeat the same shortcut or trigger **Restore Previous Frame** to return to it.
- **Global window shortcuts**: Configurable hotkeys (powered by [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts)) for maximize, restore, halves, thirds, quarters, center, and moving windows to the next display.
- **Per-app exclude list**: Skip green-button interception and hotkeys for specific apps.
- **Menu-bar only & lightweight**: Runs with `LSUIElement = YES` (no Dock icon), launch-at-login support, and zero background polling once Accessibility permission is granted.

## Requirements

- macOS 13.0 or later (Apple Silicon & Intel)
- **Accessibility** permission (**System Settings → Privacy & Security → Accessibility**)

## Default Shortcuts

All shortcuts can be customized or cleared in **Settings → Shortcuts**.

| Action | Default Shortcut |
| --- | --- |
| Maximize / Restore | `⌃ ⌥ Return` |
| Restore Previous Frame | `⌃ ⌥ Delete` |
| Left Half | `⌃ ⌥ ←` |
| Right Half | `⌃ ⌥ →` |
| Top Half | `⌃ ⌥ ↑` |
| Bottom Half | `⌃ ⌥ ↓` |
| Center | `⌃ ⌥ C` |
| Move to Next Display | `⌃ ⌥ ⌘ →` |
| Thirds & Quarters | *Unbound by default* |

## Building from Source

### Using Xcode

1. Open `Plumb.xcodeproj` in Xcode.
2. Select the **Plumb** target → **Signing & Capabilities** and choose your **Team** (recommended so macOS retains Accessibility permission across rebuilds).
3. Build and run (`⌘R`).

### Using `xcodebuild` (Release `.app` to `/Applications`)

```bash
xcodebuild -project Plumb.xcodeproj \
  -scheme Plumb \
  -configuration Release \
  -derivedDataPath build \
  build

cp -R build/Build/Products/Release/Plumb.app /Applications/
open /Applications/Plumb.app
```

> **Note:** If you build without a signing team (ad-hoc signed), macOS ties Accessibility permission to that specific build's hash. After rebuilding, remove the old **Plumb** entry (`-`) in **System Settings → Privacy & Security → Accessibility** and re-add the new `Plumb.app`.

## Running Tests

```bash
xcodebuild test -project Plumb.xcodeproj -scheme Plumb -configuration Debug -only-testing:PlumbTests
```

