import SwiftUI

struct ContentView: View {
    @Binding var section: WindowSection

    var body: some View {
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
    }
}
