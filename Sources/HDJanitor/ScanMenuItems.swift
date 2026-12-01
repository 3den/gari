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
    }

    private func scan() {
        section = .findings
        model.scan()
    }

    private func reveal() {
        if section == .findings { model.revealSelection() }
    }
}
