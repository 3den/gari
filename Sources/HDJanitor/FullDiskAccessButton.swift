import SwiftUI

/// Opens the Full Disk Access list.
struct FullDiskAccessButton: View {
    static let instructions = "Turn on HD Janitor in System Settings › Privacy & Security › Full Disk Access, then reopen it if macOS asks."
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button("Open System Settings", action: openSettings)
    }

    private func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { openURL(url) }
    }
}
