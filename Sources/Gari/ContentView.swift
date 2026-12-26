import SwiftUI

struct ContentView: View {
    @Binding var section: WindowSection
    @Environment(ScanModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $section) {
                ForEach(WindowSection.allCases) { choice in
                    Label(choice.title, systemImage: choice.symbol)
                        .tag(choice)
                }
            }
            .navigationSplitViewColumnWidth(min: 150, ideal: 170, max: 260)
        } detail: {
            switch section {
            case .findings: FindingsView()
            case .timeMachine: TimeMachineView()
            }
        }
        .navigationTitle(section.title)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                AdminModeButton()
            }
        }
        .sheet(isPresented: $model.isShowingAdminSheet) {
            AdminSheet(model: model)
        }
    }
}
