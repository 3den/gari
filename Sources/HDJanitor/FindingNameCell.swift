import SwiftUI

/// The checkbox and the finding's name. A finding that needs administrator rights has a lock in place of the checkbox,
/// because HD Janitor never moves it.
struct FindingNameCell: View {
    /// Passed in, because a table can build a cell without the window's environment.
    @Bindable var model: ScanModel
    let row: FindingRow

    var body: some View {
        HStack(spacing: 4) {
            if row.finding.needsAdmin {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(row.name)
                    .truncationMode(.middle)
                    .accessibilityLabel("\(row.name), needs administrator")
            } else {
                Toggle(row.name, isOn: $model[isChecked: row.id])
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .disabled(!model.canCheck(row))
                Text(row.name)
                    .truncationMode(.middle)
                    .accessibilityHidden(true)
            }
        }
        .help(row.finding.needsAdmin ? "\(row.name). Needs administrator rights, so HD Janitor will not move it." : row.name)
    }
}
