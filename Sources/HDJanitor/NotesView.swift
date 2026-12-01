import HDJanitorCore
import SwiftUI

/// The locations the scan could not read.
struct NotesView: View {
    @Environment(ScanModel.self) private var model
    @State private var isExpanded = false

    var body: some View {
        if !model.notes.isEmpty {
            Divider()
            DisclosureGroup(isExpanded: $isExpanded) {
                List(model.notes, id: \.self) { note in
                    LabeledContent(displayPath(note.location), value: note.reason)
                }
                .frame(height: 140)
            } label: {
                Text("\(model.notes.count.formatted()) \(model.notes.count == 1 ? "location" : "locations") could not be read. To widen coverage, give HD Janitor Full Disk Access in System Settings › Privacy & Security.")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }
}
