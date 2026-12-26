import SwiftUI

/// The findings, largest first unless the owner sorts by another column.
struct FindingsTable: View {
    @Environment(ScanModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Table(model.visibleRows, selection: $model.selection, sortOrder: $model.sortOrder) {
            TableColumn("Size", value: \.size) { row in
                Text(row.size, format: .byteCount(style: .file))
                    .monospacedDigit()
            }
            .width(min: 70, ideal: 90, max: 120)
            TableColumn("Name", value: \.name) { row in
                FindingNameCell(model: model, row: row)
            }
            .width(min: 120, ideal: 220)
            TableColumn("Location", value: \.location) { row in
                Text(row.location)
                    .truncationMode(.middle)
                    .help(row.location)
            }
            .width(min: 120, ideal: 240)
            TableColumn("Category", value: \.category)
                .width(min: 80, ideal: 110, max: 140)
            TableColumn("Risk", value: \.riskRank) { row in
                RiskLabel(risk: row.finding.risk)
            }
            .width(min: 60, ideal: 80, max: 100)
            TableColumn("Last Used", value: \.lastUsed) { row in
                LastUsedText(date: row.finding.lastUsed)
            }
            .width(min: 80, ideal: 100, max: 130)
            TableColumn("Reason", value: \.reason) { row in
                Text(row.reason)
                    .help(row.help)
            }
            .width(min: 120, ideal: 320)
        }
        // Let the focused table handle Edit > Copy, leaving text fields' shortcuts alone.
        .copyable(details(for: model.selection).map { [$0] } ?? [])
        // The menu acts on the row under the pointer, which a right-click does not select.
        .contextMenu(forSelectionType: FindingRow.ID.self) { clicked in
            if let text = details(for: clicked.first) {
                Button("Copy Details for Search") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
            }
            if !clicked.isEmpty {
                Button("Reveal in Finder") { model.reveal(clicked) }
            }
        } primaryAction: { clicked in
            model.reveal(clicked)
        }
        .overlay {
            EmptyFindingsView()
        }
    }

    private func details(for id: FindingRow.ID?) -> String? {
        guard let id else { return nil }
        return model.visibleRows.first { $0.id == id }?.finding.details
    }
}
