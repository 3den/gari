import SwiftUI

/// Select All for the rows the filters show, what is checked among them, and Move to Trash.
struct SelectionBar: View {
    @Environment(ScanModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let checked = model.checkedRows
        HStack {
            Toggle("Select All", isOn: $model.areAllShownChecked)
                .toggleStyle(.checkbox)
                .disabled(!model.canSelectAll)
                .help("Check or uncheck every finding the filters show")

            Text(checked.isEmpty ? "Nothing selected"
                 : "\(checked.count.formatted()) selected, \(checked.reduce(0) { $0 + $1.size }.formatted(.byteCount(style: .file)))")
                .monospacedDigit()
                .foregroundStyle(.secondary)

            Spacer()

            // Carries the menu item's shortcut too, because a menu item stays as it was until its menu is opened.
            Button("Move to Trash…", systemImage: "trash", action: model.askToMove)
                .keyboardShortcut(.moveToTrash)
                .disabled(!model.canMoveToTrash)
                .help("Move the checked findings that are shown to the Trash, after a confirmation")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
