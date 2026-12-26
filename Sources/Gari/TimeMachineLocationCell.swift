import SwiftUI

/// The checkbox and the folder. The path is the checkbox's label for VoiceOver, and clicking it highlights the row.
struct TimeMachineLocationCell: View {
    /// Passed in, because a table can build a cell without the window's environment.
    @Bindable var model: TimeMachineModel
    let row: TimeMachineRow

    var body: some View {
        HStack {
            Toggle(row.location, isOn: $model[isChecked: row.paths])
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(!model.canCheck(row))
            Text(row.location)
                .truncationMode(.middle)
                .help(row.location)
                .accessibilityHidden(true)
        }
    }
}
