import SwiftUI

/// What the table shows before the first scan, after a cancelled one, and when there is nothing to list.
struct EmptyFindingsView: View {
    @Environment(ScanModel.self) private var model

    var body: some View {
        ContentUnavailableView(title, systemImage: "internaldrive", description: Text(message))
            .opacity(model.visibleRows.isEmpty && !model.isScanning ? 1 : 0)
            .allowsHitTesting(false)
    }

    private var title: String {
        if model.wasCancelled { "Scan Cancelled" } else if model.hasScanned { "Nothing Found" } else { "No Scan Yet" }
    }

    private var message: String {
        if model.wasCancelled {
            "The scan stopped before it finished."
        } else if model.hasScanned {
            "The last scan found nothing to list here."
        } else {
            "Choose what to scan, then click Scan. Scanning only reads; it changes nothing on disk."
        }
    }
}
