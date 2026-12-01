import HDJanitorCore
import SwiftUI

/// The status as text, with a symbol that reinforces it.
struct BackupStatusLabel: View {
    let status: BackupStatus

    var body: some View {
        Label(status.title, systemImage: status.symbol)
            .foregroundStyle(status == .included ? .primary : .secondary)
            .help(status.explanation)
    }
}
