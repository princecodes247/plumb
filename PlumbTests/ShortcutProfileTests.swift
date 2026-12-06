import AppKit
import KeyboardShortcuts
import XCTest
@testable import Plumb

final class ShortcutProfileTests: XCTestCase {
    func testShortcutBindingRoundTrip() {
        let original = KeyboardShortcuts.Shortcut(.leftArrow, modifiers: [.control, .option])
        let binding = ShortcutBinding(shortcut: original)
        let restored = binding.shortcut

        XCTAssertEqual(restored.carbonKeyCode, original.carbonKeyCode)
        XCTAssertEqual(restored.modifiers, original.modifiers)
    }

    func testRectangleJSONImportNestedShortcuts() throws {
        let ctrlOpt = NSEvent.ModifierFlags([.control, .option]).rawValue
        let json = """
        {
          "bundleIdentifier": "com.knollsoft.Rectangle",
          "shortcuts": {
            "leftHalf": { "keyCode": 123, "modifierFlags": \(ctrlOpt) },
            "rightHalf": { "keyCode": 124, "modifierFlags": \(ctrlOpt) },
            "maximize": { "keyCode": 36, "modifierFlags": \(ctrlOpt) }
          }
        }
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        let bindings = try XCTUnwrap(RectangleImporter.importFromJSONData(data))

        XCTAssertEqual(bindings.count, 3)
        XCTAssertEqual(bindings[WindowLayout.leftHalf.rawValue]?.carbonKeyCode, 123)
        XCTAssertEqual(bindings[WindowLayout.rightHalf.rawValue]?.carbonKeyCode, 124)
        XCTAssertEqual(bindings[WindowLayout.maximize.rawValue]?.carbonKeyCode, 36)
    }

    func testProfileJSONRoundTrip() throws {
        let profile = ShortcutProfile.rectanglePreset
        let data = try JSONEncoder().encode(profile)
        let decoded = try JSONDecoder().decode(ShortcutProfile.self, from: data)

        XCTAssertEqual(decoded.name, "Rectangle")
        XCTAssertEqual(decoded.bindings, profile.bindings)
    }
}

