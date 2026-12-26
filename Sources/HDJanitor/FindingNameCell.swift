import SwiftUI

/// The checkbox and the finding's name. A finding that needs administrator rights has a lock, which takes the checkbox's
/// place outside admin mode, because only admin mode moves it.
struct FindingNameCell: View {
    /// Passed in, because a table can build a cell without the window's environment.
    @Bindable var model: ScanModel
    let row: FindingRow

    var body: some View {
        let needsAdmin = row.finding.needsAdmin
        let hasCheckbox = !needsAdmin || model.isAdmin
        HStack(spacing: 4) {
            if hasCheckbox {
                Toggle(needsAdmin ? "\(row.name), needs administrator" : row.name, isOn: $model[isChecked: row.id])
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .disabled(!model.canCheck(row))
            }
            if needsAdmin {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            Text(row.name)
                .truncationMode(.middle)
                .accessibilityLabel("\(row.name), needs administrator")
                .accessibilityHidden(hasCheckbox)
        }
        .help(nameHelp)
    }

    private var nameHelp: String {
        var text = row.name
        if row.finding.needsAdmin {
            text += model.isAdmin ? ". Needs administrator rights, which admin mode has."
                                  : ". Needs administrator rights. Turn on Admin Mode to move it."
        }
        if let details = row.finding.details { text += "\n" + details }
        return text
    }
}
