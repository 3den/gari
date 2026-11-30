import SwiftUI

/// What the table shows before the first scan and when a scan finds nothing.
struct EmptyFindingsView: View {
    @Environment(ScanModel.self) private var model

    var body: some View {
        ContentUnavailableView(title, systemImage: "internaldrive", description: Text(message))
            .opacity(model.visibleRows.isEmpty && !model.isScanning ? 1 : 0)
            .allowsHitTesting(false)
    }

    private var title: String {
        model.hasScanned ? "Nothing Found" : "No Scan Yet"
    }

    private var message: String {
        model.hasScanned
            ? "This scope and category hold nothing worth removing."
            : "Choose what to scan, then click Scan. Scanning only reads; it changes nothing on disk."
    }
}
