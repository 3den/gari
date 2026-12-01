import HDJanitorCore
import SwiftUI

/// A change that waits for the owner's password.
struct PendingChange: Identifiable, Hashable {
    let change: ExclusionChange
    let paths: [String]

    var id: Self { self }

    /// What will happen, as the sheet's question.
    var title: String {
        let folders = paths.count == 1 ? displayPath(URL(filePath: paths[0])) : "\(paths.count.formatted()) folders"
        return switch change {
        case .exclude: "Exclude \(folders) from Time Machine backups?"
        case .include: "Let Time Machine back up \(folders) again?"
        }
    }

    var action: LocalizedStringKey {
        switch change {
        case .exclude: "Exclude"
        case .include: "Remove Exclusion"
        }
    }
}
