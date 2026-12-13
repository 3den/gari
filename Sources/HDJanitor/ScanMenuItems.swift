import SwiftUI

/// A view, so that the items follow the model as it changes.
struct ScanMenuItems: View {
    let model: ScanModel
    /// Read again when an item is used, because a menu that has not been opened since can be out of date.
    @Binding var section: WindowSection

    var body: some View {
        Button("Scan", action: scan)
            .keyboardShortcut("r")
            .disabled(!model.canScan)
        Button("Cancel Scan", action: model.cancel)
            .keyboardShortcut(".")
            .disabled(!model.isScanning)
        Divider()
        Button("Reveal in Finder", action: reveal)
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(section != .findings || !model.canReveal)
        Divider()
        Button(model.areAllShownChecked ? "Deselect All Shown" : "Select All Shown", action: selectAll)
            .disabled(section != .findings || !model.canSelectAll)
        Button("Move to Trash…", action: moveToTrash)
            .keyboardShortcut(.moveToTrash)
            .disabled(section != .findings || !model.canMoveToTrash)
    }

    private func scan() {
        section = .findings
        model.scan()
    }

    private func reveal() {
        if section == .findings { model.revealSelection() }
    }

    // Nothing is checked or moved while the checkboxes are out of sight.

    private func selectAll() {
        if section == .findings { model.areAllShownChecked.toggle() }
    }

    private func moveToTrash() {
        if section == .findings { model.askToMove() }
    }
}
