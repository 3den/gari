import SwiftUI

@main
struct HDJanitorApp: App {
    @State private var model = ScanModel()

    var body: some Scene {
        Window("HD Janitor", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 760, minHeight: 420)
        }
        .defaultSize(width: 1100, height: 680)
        .commands {
            ScanCommands(model: model)
        }
    }
}
