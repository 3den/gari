import SwiftUI

@main
struct HDJanitorApp: App {
    @State private var model = ScanModel()
    @State private var timeMachine = TimeMachineModel()
    @AppStorage("section") private var section = WindowSection.findings

    var body: some Scene {
        Window("HD Janitor", id: "main") {
            ContentView(section: $section)
                .environment(model)
                .environment(timeMachine)
                .frame(minWidth: 900, minHeight: 420)
        }
        .defaultSize(width: 1280, height: 680)
        .commands {
            SectionCommands(section: $section)
            ScanCommands(model: model, section: $section)
            TimeMachineCommands(model: timeMachine, section: $section)
        }
    }
}
