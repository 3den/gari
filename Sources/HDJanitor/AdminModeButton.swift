import SwiftUI

/// The toolbar button of both sections that opens the Admin Mode sheet. In admin mode it shows a warning icon on a
/// highlighted background.
struct AdminModeButton: View {
    @Environment(ScanModel.self) private var model

    var body: some View {
        let active = model.isAdmin
        Button(action: model.showAdminSheet) {
            Label {
                Text("Admin Mode")
            } icon: {
                // Reserve the larger symbol's space in both modes.
                ZStack {
                    Image(systemName: "lock.shield").opacity(active ? 0 : 1)
                    Image(systemName: "exclamationmark.triangle.fill").opacity(active ? 1 : 0)
                }
            }
        }
        .labelStyle(.titleAndIcon)
        .background(.orange.quaternary.opacity(active ? 1 : 0), in: .buttonBorder)
        .accessibilityValue(active ? "On" : "Off")
        .help(active ? "Admin mode is on. HD Janitor can read and move what other accounts and macOS own."
              : "Let HD Janitor read and move what your account cannot, after a warning and your password")
        .disabled(!model.canChangeAdminMode)
    }
}
