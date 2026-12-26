import SwiftUI

/// Names the detectors that are running, how much they have examined, and where they are.
struct ScanProgressView: View {
    @Environment(ScanModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text("Scanning: \(model.runningDetectors.formatted(.list(type: .and)))")
            Text("\(model.examined.formatted()) items examined")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                // Counts arrive in large steps, so a small scan never has one.
                .opacity(model.examined == 0 ? 0 : 1)
            Text(model.currentLocation)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .opacity(model.isScanning ? 1 : 0)
        .accessibilityHidden(!model.isScanning)
    }
}
