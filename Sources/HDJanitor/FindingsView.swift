import SwiftUI

/// The scan and what it found.
struct FindingsView: View {
    @Environment(ScanModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            ScanControls()
            Divider()
            FilterBar()
            FindingsTable()
            Divider()
            SelectionBar()
            NotesView(notes: model.notes) { count in
                "\(count.formatted()) \(count == 1 ? "location" : "locations") could not be read. To widen coverage, give HD Janitor Full Disk Access in System Settings › Privacy & Security."
            }
        }
        .sheet(item: $model.pendingMove) { pending in
            TrashSheet(pending: pending, model: model)
        }
        .alert("HD Janitor cannot scan this", isPresented: $model.isShowingRefusal) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.refusal ?? "")
        }
    }
}
