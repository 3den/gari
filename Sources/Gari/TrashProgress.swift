import SwiftUI

/// The move as it runs. Stopping lets the current item finish.
struct TrashProgress: View {
    let total: Int
    let model: ScanModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ProgressView(value: Double(model.movedSoFar), total: Double(max(total, 1))) {
                Text("Checking and moving \(model.movedSoFar.formatted()) of \(total.formatted())…")
                    .monospacedDigit()
            }
            HStack {
                Spacer()
                Button("Stop", role: .cancel, action: model.cancelMove)
                    .keyboardShortcut(.cancelAction)
                    .help("Stop after the current item. What already moved stays in the Trash.")
            }
        }
    }
}
