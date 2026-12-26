import SwiftUI

/// The Time Machine shortcuts, which the menu and the window share. None uses Shift, which a button in a window ignores.
extension KeyboardShortcut {
    static let refreshExclusions = KeyboardShortcut("r", modifiers: [.command, .option])
    static let excludeSelected = KeyboardShortcut("e")
    static let removeExclusion = KeyboardShortcut("e", modifiers: [.command, .option])
    static let revealExclusion = KeyboardShortcut("f", modifiers: [.command, .option])
}
