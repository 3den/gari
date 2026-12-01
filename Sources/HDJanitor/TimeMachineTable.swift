import HDJanitorCore
import SwiftUI

/// The suggestions and the folders that are excluded now, each largest first unless the owner sorts by another column.
struct TimeMachineTable: View {
    @Environment(TimeMachineModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Table(of: TimeMachineRow.self, selection: $model.selection, sortOrder: $model.sortOrder) {
            TableColumn("Location", value: \.location) { row in
                TimeMachineLocationCell(model: model, row: row)
            }
            .width(min: 240, ideal: 480)
            TableColumn("Size", value: \.sortSize) { row in
                Text(row.sizeText)
                    .monospacedDigit()
                    .foregroundStyle(row.size == nil ? .secondary : .primary)
            }
            .width(min: 80, ideal: 100, max: 140)
            TableColumn("Status", value: \.statusTitle) { row in
                BackupStatusLabel(status: row.status)
            }
            .width(min: 110, ideal: 140)
        } rows: {
            // AppKit warns about a section that is empty first and filled later.
            if !model.suggested.isEmpty {
                Section("Suggested") {
                    ForEach(model.suggested)
                }
            }
            if !model.excluded.isEmpty {
                Section("Excluded Now") {
                    ForEach(model.excluded) { row in
                        if row.children.isEmpty {
                            TableRow(row)
                        } else {
                            DisclosureTableRow(row) {
                                ForEach(row.children)
                            }
                        }
                    }
                }
            }
        }
        // The menu acts on the rows under the pointer, which a right-click does not select.
        .contextMenu(forSelectionType: TimeMachineRow.ID.self) { clicked in
            if model.canExclude(clicked) {
                Button("Exclude from Backups") { model.exclude(clicked) }
            }
            if model.canInclude(clicked) {
                Button("Remove Exclusion") { model.include(clicked) }
            }
            if !clicked.isEmpty {
                Divider()
                Button("Reveal in Finder") { model.reveal(clicked) }
            }
        } primaryAction: { clicked in
            model.reveal(clicked)
        }
        .onKeyPress(.space) {
            model.toggleSelection()
            return .handled
        }
        .background {
            // Answers the shortcut while the menu item is out of date, as the toolbar does for the others.
            Button("Reveal in Finder", action: model.revealSelection)
                .keyboardShortcut(.revealExclusion)
                .hidden()
        }
        .overlay {
            if model.hasLoaded && !model.isBusy && model.suggested.isEmpty && model.excluded.isEmpty {
                ContentUnavailableView("Nothing to Exclude", systemImage: WindowSection.timeMachine.symbol,
                                       description: Text("Time Machine excludes no folder by its path, and none of the known cache folders is on this Mac."))
            }
        }
    }
}
