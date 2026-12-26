import SwiftUI

/// The move to the Trash from question to account: what will move, the move as it runs, and what happened to each item.
struct TrashSheet: View {
    let pending: PendingMove
    let model: ScanModel

    var body: some View {
        Group {
            if let results = model.moveResults {
                TrashResults(results: results, model: model)
            } else if model.isMoving {
                TrashProgress(total: pending.findings.reduce(0) { $0 + $1.items.count }, model: model)
            } else {
                TrashConfirmation(pending: pending, model: model)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 540)
        .interactiveDismissDisabled(model.isMoving)
    }
}
