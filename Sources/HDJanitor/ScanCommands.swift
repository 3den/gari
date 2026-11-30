import SwiftUI

/// The Scan menu: every action in the window also has a menu item and a shortcut.
struct ScanCommands: Commands {
    let model: ScanModel

    var body: some Commands {
        CommandMenu("Scan") {
            ScanMenuItems(model: model)
        }
    }
}
