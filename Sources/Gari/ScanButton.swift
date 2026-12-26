import SwiftUI

/// Scan while idle, Cancel while a scan runs.
struct ScanButton: View {
    @Environment(ScanModel.self) private var model

    var body: some View {
        if model.isScanning {
            Button("Cancel", systemImage: "xmark.circle", action: model.cancel)
                .keyboardShortcut(.cancelAction)
                .help("Stop the scan and keep what it found so far")
        } else {
            Button("Scan", systemImage: "magnifyingglass", action: model.scan)
                .buttonStyle(.borderedProminent)
                .disabled(!model.canScan)
                .help("Scan the chosen scope")
        }
    }
}
