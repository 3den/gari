import SwiftUI

/// The View menu's sidebar and section items.
struct SectionCommands: Commands {
    @Binding var section: WindowSection

    var body: some Commands {
        SidebarCommands()
        CommandGroup(after: .sidebar) {
            ForEach(WindowSection.allCases) { choice in
                Button(choice.title) { section = choice }
                    .keyboardShortcut(choice.shortcut)
            }
            Divider()
        }
    }
}
