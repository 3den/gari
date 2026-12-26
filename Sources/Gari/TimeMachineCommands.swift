import SwiftUI

/// The Time Machine menu: Refresh, the two changes, and Reveal in Finder, with their shortcuts.
struct TimeMachineCommands: Commands {
    let model: TimeMachineModel
    @Binding var section: WindowSection

    var body: some Commands {
        CommandMenu("Time Machine") {
            TimeMachineMenuItems(model: model, section: $section)
        }
    }
}
