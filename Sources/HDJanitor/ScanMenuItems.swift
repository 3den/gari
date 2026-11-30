import SwiftUI

/// A view, so that the items follow the model as it changes.
struct ScanMenuItems: View {
    let model: ScanModel

    var body: some View {
        Button("Scan", action: model.scan)
            .keyboardShortcut("r")
            .disabled(!model.canScan)
        Button("Cancel Scan", action: model.cancel)
            .keyboardShortcut(".")
            .disabled(!model.isScanning)
        Divider()
        Button("Reveal in Finder", action: model.revealSelection)
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(model.selection == nil)
    }
}
