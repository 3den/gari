import SwiftUI

/// The toolbar button of both sections that opens the Admin Mode sheet. In admin mode it shows a warning icon on a
/// highlighted background.
struct AdminModeButton: View {
    @Environment(ScanModel.self) private var model

    var body: some View {
        Group {
            if model.isAdmin {
                Button("Admin Mode", systemImage: "exclamationmark.triangle.fill", action: model.showAdminSheet)
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .help("Admin mode is on: HD Janitor reads and moves what other accounts and macOS own")
            } else {
                Button("Admin Mode", systemImage: "lock.shield", action: model.showAdminSheet)
                    .help("Let HD Janitor read and move what your account cannot, after a warning and your password")
            }
        }
        .labelStyle(.titleAndIcon)
        .disabled(!model.canChangeAdminMode)
    }
}
