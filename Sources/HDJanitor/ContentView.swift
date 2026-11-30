import SwiftUI

struct ContentView: View {
    @Environment(ScanModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            ScanControls()
            Divider()
            FilterBar()
            FindingsTable()
            NotesView()
        }
        .alert("HD Janitor cannot scan this", isPresented: $model.isShowingRefusal) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.refusal ?? "")
        }
    }
}
