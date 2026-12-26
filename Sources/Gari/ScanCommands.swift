import SwiftUI

/// The Scan menu: Scan, Cancel, Reveal in Finder, Select All Shown, and Move to Trash, with their shortcuts.
struct ScanCommands: Commands {
    let model: ScanModel
    @Binding var section: WindowSection

    var body: some Commands {
        CommandMenu("Scan") {
            ScanMenuItems(model: model, section: $section)
        }
    }
}
