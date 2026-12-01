import HDJanitorCore
import SwiftUI

/// Locations that need the owner's attention, behind one line that counts them.
struct NotesView: View {
    let notes: [ScanNote]
    let title: (Int) -> String
    @State private var isExpanded = false

    var body: some View {
        if !notes.isEmpty {
            Divider()
            DisclosureGroup(isExpanded: $isExpanded) {
                List(notes, id: \.self) { note in
                    LabeledContent(displayPath(note.location), value: note.reason)
                }
                .frame(height: 140)
            } label: {
                Text(title(notes.count))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }
}
