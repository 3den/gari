import SwiftUI

/// A view, so that the items follow the model as it changes.
struct TimeMachineMenuItems: View {
    let model: TimeMachineModel
    /// Read again when an item is used, because a menu that has not been opened since can be out of date.
    @Binding var section: WindowSection

    var body: some View {
        Button("Refresh", action: refresh)
            .keyboardShortcut(.refreshExclusions)
            .disabled(model.isBusy)
        Divider()
        Button("Exclude Selected", action: exclude)
            .keyboardShortcut(.excludeSelected)
            .disabled(section != .timeMachine || !model.canExcludeChecked)
        Button("Remove Exclusion", action: include)
            .keyboardShortcut(.removeExclusion)
            .disabled(section != .timeMachine || !model.canIncludeChecked)
        Divider()
        Button("Reveal in Finder", action: reveal)
            .keyboardShortcut(.revealExclusion)
            .disabled(section != .timeMachine || model.selection.isEmpty)
    }

    private func refresh() {
        section = .timeMachine
        model.refresh()
    }

    // Nothing changes while the checkboxes are out of sight.

    private func exclude() {
        if section == .timeMachine { model.excludeChecked() }
    }

    private func include() {
        if section == .timeMachine { model.includeChecked() }
    }

    private func reveal() {
        if section == .timeMachine { model.revealSelection() }
    }
}
