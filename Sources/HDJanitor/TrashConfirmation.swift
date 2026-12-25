import SwiftUI

/// What will move, by risk. Caution items move only after a second yes that names each one.
struct TrashConfirmation: View {
    let pending: PendingMove
    @Bindable var model: ScanModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(pending.title)
                .font(.headline)
            Text("Each item is checked again first. One that changed since the scan, or that is in use, stays where it is. Put Back in Finder returns what moved.")
                .foregroundStyle(.secondary)

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                ForEach(pending.totals) { total in
                    GridRow {
                        RiskLabel(risk: total.risk)
                        Text("\(total.count.formatted()) \(total.count == 1 ? "finding" : "findings")")
                        Text(total.size, format: .byteCount(style: .file))
                            .gridColumnAlignment(.trailing)
                    }
                    .monospacedDigit()
                }
            }

            if !pending.review.isEmpty {
                Text("Review: unique to this Mac")
                    .font(.subheadline.bold())
                PathList(lines: pending.review)
            }
            if !pending.caution.isEmpty {
                Toggle("Also move these caution items. Removing them could break software, or the finding is uncertain.",
                       isOn: $model.acknowledgesCaution)
                    .toggleStyle(.checkbox)
                PathList(lines: pending.caution)
            }
            if !pending.needsAdmin.isEmpty {
                Label("Needs administrator rights", systemImage: "exclamationmark.triangle")
                    .font(.subheadline.bold())
                Text("These move as administrator into your Trash, with no Put Back. Removing them can stop software working for every account on this Mac. To restore one, drag it out of the Trash, which asks for your password.")
                    .foregroundStyle(.secondary)
                PathList(lines: pending.needsAdmin)
            }
            if pending.hasLaunchItem {
                Label("Moving a launch item's file does not stop a job that is already loaded. It keeps running until the next logout or restart.",
                      systemImage: "info.circle")
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: model.cancelMove)
                    .keyboardShortcut(.cancelAction)
                Button("Move to Trash", action: model.confirmMove)
                    .disabled(!pending.caution.isEmpty && !model.acknowledgesCaution)
            }
        }
    }
}
