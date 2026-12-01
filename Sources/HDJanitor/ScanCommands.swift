import SwiftUI

/// The Scan menu: Scan, Cancel, and Reveal in Finder, with their shortcuts.
struct ScanCommands: Commands {
    let model: ScanModel
    @Binding var section: WindowSection

    var body: some Commands {
        CommandMenu("Scan") {
            ScanMenuItems(model: model, section: $section)
        }
    }
}
