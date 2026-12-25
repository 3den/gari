import SwiftUI

/// What will move, by risk. Caution items move only after a second yes that names each one.
struct TrashConfirmation: View {
    let pending: PendingMove
    @Bindable var model: ScanModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(pending.title)
                .font(.title3.bold())
            Text("HD Janitor skips items in use or changed since the scan.")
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

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if !pending.needsAdmin.isEmpty {
                        Label("Moving items as administrator can stop apps from working for everyone on this Mac.",
                              systemImage: "exclamationmark.triangle")
                        Text("To restore those items, drag them out of the Trash and enter your password when asked. For other items, use Put Back in Finder.")
                    } else {
                        Text("To restore an item, select it in the Trash and choose File › Put Back.")
                    }
                    if pending.hasLaunchItem {
                        Label("A launch item may keep running until you log out or restart.",
                              systemImage: "info.circle")
                    }
                    PathList(title: "Needs administrator rights", lines: pending.needsAdmin)
                    PathList(title: "Caution items may still be needed", lines: pending.caution)
                    PathList(title: "Review items unique to this Mac", lines: pending.review)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            .frame(maxHeight: 320)
            .background(.background, in: .rect(cornerRadius: 8))

            if !pending.caution.isEmpty {
                Toggle("I understand that moving the caution items could break apps.",
                       isOn: $model.acknowledgesCaution)
                    .toggleStyle(.checkbox)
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
