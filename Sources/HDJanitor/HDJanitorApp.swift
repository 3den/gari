import SwiftUI

@main
struct HDJanitorApp: App {
    @State private var model = ScanModel()
    @State private var timeMachine = TimeMachineModel()
    @AppStorage("section") private var section = WindowSection.findings

    init() {
        // A bare executable, as `swift run` and the debugger start it, has no Info.plist,
        // so macOS keeps it in the background with its window behind the active app.
        if Bundle.main.bundleIdentifier == nil {
            NSApplication.shared.setActivationPolicy(.regular)
            // Activation has no effect before the app finishes launching.
            Task { @MainActor in NSApplication.shared.activate(ignoringOtherApps: true) }
        }
    }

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
