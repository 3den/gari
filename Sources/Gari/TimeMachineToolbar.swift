import SwiftUI

/// The section's controls. They carry the shortcuts of the Time Machine menu too, because a menu item stays as it was
/// until its menu is opened, and a disabled item does not answer its shortcut.
struct TimeMachineToolbar: View {
    @Environment(TimeMachineModel.self) private var model

    var body: some View {
        Group {
            Button("Refresh", systemImage: "arrow.clockwise", action: model.refresh)
                .keyboardShortcut(.refreshExclusions)
                .disabled(model.isBusy)
                .help("Read the list, the sizes, and the statuses again")
            Button("Remove Exclusion", systemImage: "minus.circle", action: model.includeChecked)
                .keyboardShortcut(.removeExclusion)
                .disabled(!model.canIncludeChecked)
                .help("Let Time Machine back up the checked folders that are excluded now")
            Button("Exclude Selected", systemImage: "plus.circle", action: model.excludeChecked)
                .keyboardShortcut(.excludeSelected)
                .disabled(!model.canExcludeChecked)
                .help("Leave the checked suggestions out of Time Machine backups")
        }
        .labelStyle(.titleAndIcon)
    }
}
