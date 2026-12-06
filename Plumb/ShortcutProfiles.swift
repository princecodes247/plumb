import AppKit
import KeyboardShortcuts

/// Serializable representation of a keyboard shortcut.
struct ShortcutBinding: Codable, Equatable {
    let carbonKeyCode: Int
    let modifierFlags: UInt

    init(carbonKeyCode: Int, modifierFlags: UInt) {
        self.carbonKeyCode = carbonKeyCode
        self.modifierFlags = modifierFlags
    }

    init(shortcut: KeyboardShortcuts.Shortcut) {
        self.carbonKeyCode = shortcut.carbonKeyCode
        let cleanModifiers = shortcut.modifiers.intersection([.command, .option, .control, .shift])
        self.modifierFlags = cleanModifiers.rawValue
    }

    var shortcut: KeyboardShortcuts.Shortcut {
        let mods = NSEvent.ModifierFlags(rawValue: modifierFlags)
            .intersection([.command, .option, .control, .shift])
        return KeyboardShortcuts.Shortcut(
            KeyboardShortcuts.Key(rawValue: carbonKeyCode),
            modifiers: mods
        )
    }
}

/// Named collection of shortcut bindings keyed by `WindowLayout.rawValue`.
struct ShortcutProfile: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var bindings: [String: ShortcutBinding]

    init(id: UUID = UUID(), name: String, bindings: [String: ShortcutBinding]) {
        self.id = id
        self.name = name
        self.bindings = bindings
    }

    /// Captures the currently active `KeyboardShortcuts` bindings into a dictionary.
    static func captureCurrentBindings() -> [String: ShortcutBinding] {
        var result: [String: ShortcutBinding] = [:]
        for layout in WindowLayout.allCases {
            if let shortcut = KeyboardShortcuts.getShortcut(for: layout.shortcutName) {
                result[layout.rawValue] = ShortcutBinding(shortcut: shortcut)
            }
        }
        return result
    }

    /// Plumb's built-in default profile.
    static var defaultProfile: ShortcutProfile {
        var bindings: [String: ShortcutBinding] = [:]
        for layout in WindowLayout.allCases {
            if let shortcut = layout.shortcutName.defaultShortcut {
                bindings[layout.rawValue] = ShortcutBinding(shortcut: shortcut)
            }
        }
        return ShortcutProfile(name: "Default", bindings: bindings)
    }

    /// Preset matching Rectangle's classic default shortcuts.
    static var rectanglePreset: ShortcutProfile {
        let map: [(WindowLayout, KeyboardShortcuts.Shortcut)] = [
            (.maximize, .init(.return, modifiers: [.control, .option])),
            (.restore, .init(.delete, modifiers: [.control, .option])),
            (.leftHalf, .init(.leftArrow, modifiers: [.control, .option])),
            (.rightHalf, .init(.rightArrow, modifiers: [.control, .option])),
            (.topHalf, .init(.upArrow, modifiers: [.control, .option])),
            (.bottomHalf, .init(.downArrow, modifiers: [.control, .option])),
            (.leftThird, .init(.d, modifiers: [.control, .option])),
            (.centerThird, .init(.f, modifiers: [.control, .option])),
            (.rightThird, .init(.g, modifiers: [.control, .option])),
            (.firstTwoThirds, .init(.e, modifiers: [.control, .option])),
            (.lastTwoThirds, .init(.t, modifiers: [.control, .option])),
            (.topLeft, .init(.u, modifiers: [.control, .option])),
            (.topRight, .init(.i, modifiers: [.control, .option])),
            (.bottomLeft, .init(.j, modifiers: [.control, .option])),
            (.bottomRight, .init(.k, modifiers: [.control, .option])),
            (.center, .init(.c, modifiers: [.control, .option])),
            (.nextDisplay, .init(.rightArrow, modifiers: [.control, .option, .command])),
        ]
        var bindings: [String: ShortcutBinding] = [:]
        for (layout, shortcut) in map {
            bindings[layout.rawValue] = ShortcutBinding(shortcut: shortcut)
        }
        return ShortcutProfile(name: "Rectangle", bindings: bindings)
    }
}

/// Imports shortcut mappings from Rectangle (`com.knollsoft.Rectangle` defaults or exported `RectangleConfig.json`).
enum RectangleImporter {
    /// Maps Rectangle preference keys to Plumb `WindowLayout` cases.
    private static let keyMap: [String: WindowLayout] = [
        "maximize": .maximize,
        "restore": .restore,
        "leftHalf": .leftHalf,
        "rightHalf": .rightHalf,
        "topHalf": .topHalf,
        "bottomHalf": .bottomHalf,
        "leftThird": .leftThird,
        "centerThird": .centerThird,
        "rightThird": .rightThird,
        "firstTwoThirds": .firstTwoThirds,
        "lastTwoThirds": .lastTwoThirds,
        "topLeft": .topLeft,
        "topRight": .topRight,
        "bottomLeft": .bottomLeft,
        "bottomRight": .bottomRight,
        "center": .center,
        "nextDisplay": .nextDisplay,
    ]

    /// Returns true if Rectangle's UserDefaults domain contains at least one recognized shortcut.
    static var isInstalledPreferencesAvailable: Bool {
        guard let suite = UserDefaults(suiteName: "com.knollsoft.Rectangle") else { return false }
        return keyMap.keys.contains { suite.dictionary(forKey: $0) != nil }
    }

    /// Reads shortcuts directly from Rectangle's `UserDefaults` (`com.knollsoft.Rectangle`).
    static func importFromInstalledPreferences() -> [String: ShortcutBinding]? {
        guard let suite = UserDefaults(suiteName: "com.knollsoft.Rectangle") else { return nil }
        var bindings: [String: ShortcutBinding] = [:]
        for (rectKey, layout) in keyMap {
            if let dict = suite.dictionary(forKey: rectKey),
               let binding = parseRectangleEntry(dict) {
                bindings[layout.rawValue] = binding
            }
        }
        return bindings.isEmpty ? nil : bindings
    }

    /// Parses an exported `RectangleConfig.json` file (either `{ "shortcuts": { ... } }` or flat `{ "leftHalf": { ... } }`).
    static func importFromJSONData(_ data: Data) -> [String: ShortcutBinding]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let shortcutsDict = (root["shortcuts"] as? [String: Any]) ?? root
        var bindings: [String: ShortcutBinding] = [:]

        for (rectKey, layout) in keyMap {
            if let entry = shortcutsDict[rectKey] as? [String: Any],
               let binding = parseRectangleEntry(entry) {
                bindings[layout.rawValue] = binding
            }
        }
        return bindings.isEmpty ? nil : bindings
    }

    private static func parseRectangleEntry(_ dict: [String: Any]) -> ShortcutBinding? {
        guard let keyCode = (dict["keyCode"] as? NSNumber)?.intValue,
              let rawModifiers = (dict["modifierFlags"] as? NSNumber)?.uintValue
        else {
            return nil
        }
        let cleanModifiers = NSEvent.ModifierFlags(rawValue: rawModifiers)
            .intersection([.command, .option, .control, .shift])
            .rawValue
        return ShortcutBinding(carbonKeyCode: keyCode, modifierFlags: cleanModifiers)
    }
}
