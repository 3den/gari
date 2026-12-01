import HDJanitorCore
import SwiftUI

/// What Time Machine excludes, what it could exclude, and the controls that change it.
struct TimeMachineView: View {
    @Environment(TimeMachineModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            if let problem = model.problem {
                ExclusionProblemView(problem: problem)
            } else {
                TimeMachineTable()
                NotesView(notes: model.failures) { count in
                    "\(count.formatted()) \(count == 1 ? "folder" : "folders") could not be changed."
                }
                NotesView(notes: model.stillExcluded) { count in
                    "\(count.formatted()) \(count == 1 ? "folder is" : "folders are") off the list and still not backed up."
                }
                NotesView(notes: model.notes) { count in
                    "Sizes leave out \(count.formatted()) \(count == 1 ? "location" : "locations") that HD Janitor is not allowed to read."
                }
                Divider()
                TimeMachineStatusBar()
            }
        }
        .toolbar {
            ToolbarItemGroup {
                TimeMachineToolbar()
            }
        }
        .sheet(item: $model.pending) { pending in
            PasswordSheet(pending: pending, model: model)
        }
        .alert("Full Disk Access Needed", isPresented: $model.isShowingAccessAlert) {
            FullDiskAccessButton()
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Time Machine did not accept the change. \(FullDiskAccessButton.instructions)")
        }
        .onAppear(perform: model.loadIfNeeded)
    }
}
