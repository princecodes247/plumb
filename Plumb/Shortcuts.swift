import AppKit
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    static let maximize = Self("maximize", default: .init(.return, modifiers: [.control, .option]))
    static let restore = Self("restore", default: .init(.delete, modifiers: [.control, .option]))
    static let leftHalf = Self("leftHalf", default: .init(.leftArrow, modifiers: [.control, .option]))
    static let rightHalf = Self("rightHalf", default: .init(.rightArrow, modifiers: [.control, .option]))
    static let topHalf = Self("topHalf", default: .init(.upArrow, modifiers: [.control, .option]))
    static let bottomHalf = Self("bottomHalf", default: .init(.downArrow, modifiers: [.control, .option]))

    static let leftThird = Self("leftThird")
    static let centerThird = Self("centerThird")
    static let rightThird = Self("rightThird")
    static let firstTwoThirds = Self("firstTwoThirds")
    static let lastTwoThirds = Self("lastTwoThirds")

    static let topLeft = Self("topLeft")
    static let topRight = Self("topRight")
    static let bottomLeft = Self("bottomLeft")
    static let bottomRight = Self("bottomRight")

    static let center = Self("center", default: .init(.c, modifiers: [.control, .option]))
    static let nextDisplay = Self("nextDisplay", default: .init(.rightArrow, modifiers: [.control, .option, .command]))
}

extension WindowLayout {
    var shortcutName: KeyboardShortcuts.Name {
        switch self {
        case .maximize: return .maximize
        case .restore: return .restore
        case .leftHalf: return .leftHalf
        case .rightHalf: return .rightHalf
        case .topHalf: return .topHalf
        case .bottomHalf: return .bottomHalf
        case .leftThird: return .leftThird
        case .centerThird: return .centerThird
        case .rightThird: return .rightThird
        case .firstTwoThirds: return .firstTwoThirds
        case .lastTwoThirds: return .lastTwoThirds
        case .topLeft: return .topLeft
        case .topRight: return .topRight
        case .bottomLeft: return .bottomLeft
        case .bottomRight: return .bottomRight
        case .center: return .center
        case .nextDisplay: return .nextDisplay
        }
    }

    static var primaryLayouts: [WindowLayout] {
        [.maximize, .restore, .leftHalf, .rightHalf, .topHalf, .bottomHalf, .center, .nextDisplay]
    }

    static var thirdLayouts: [WindowLayout] {
        [.leftThird, .centerThird, .rightThird, .firstTwoThirds, .lastTwoThirds]
    }

    static var quarterLayouts: [WindowLayout] {
        [.topLeft, .topRight, .bottomLeft, .bottomRight]
    }
}

