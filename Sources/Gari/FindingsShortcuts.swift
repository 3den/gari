import SwiftUI

/// The Findings shortcut that the menu and the window share. It uses no Shift, which a button in a window ignores.
extension KeyboardShortcut {
    static let moveToTrash = KeyboardShortcut(.delete)
}
