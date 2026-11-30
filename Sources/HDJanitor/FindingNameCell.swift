import SwiftUI

/// The finding's name, with a lock when the owner cannot move it without administrator rights.
struct FindingNameCell: View {
    let row: FindingRow

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "lock.fill")
                .foregroundStyle(.secondary)
                .opacity(row.finding.needsAdmin ? 1 : 0)
                .accessibilityHidden(true)
            Text(row.name)
                .truncationMode(.middle)
        }
        .help(row.finding.needsAdmin ? "\(row.name). Needs administrator rights, so HD Janitor will not move it." : row.name)
        .accessibilityLabel(row.finding.needsAdmin ? "\(row.name), needs administrator" : row.name)
    }
}
