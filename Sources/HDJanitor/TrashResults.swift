import HDJanitorCore
import SwiftUI

/// What the move did with each item: the ones that stayed first, with the reason.
struct TrashResults: View {
    let results: [MoveResult]
    let model: ScanModel

    var body: some View {
        let movedCount = results.count { $0.outcome.isMoved }
        let stayed = results.count - movedCount
        VStack(alignment: .leading, spacing: 12) {
            Text(movedCount == 0 ? "Nothing was moved"
                 : "Moved \(movedCount.formatted()) \(movedCount == 1 ? "item" : "items"), \(results.movedSize.formatted(.byteCount(style: .file)))")
                .font(.headline)
            if movedCount > 0 {
                Text("The space is released when you empty the Trash. Until then, Put Back in Finder returns an item to its place.")
                    .foregroundStyle(.secondary)
                if model.pendingMove?.needsAdmin.isEmpty == false {
                    Text("What needed administrator rights is in your Trash too, with no Put Back. Drag it out of the Trash to restore it.")
                        .foregroundStyle(.secondary)
                }
            }
            if stayed > 0 {
                Text("\(stayed.formatted()) \(stayed == 1 ? "item" : "items") stayed where \(stayed == 1 ? "it was" : "they were").")
            }

            List(results.filter { !$0.outcome.isMoved } + results.filter(\.outcome.isMoved), id: \.self) { result in
                LabeledContent(displayPath(result.item.url), value: result.outcome.title)
                    .help(displayPath(result.item.url))
            }
            .frame(height: min(CGFloat(results.count) * 24 + 16, 220))

            if results.contains(where: { $0.outcome == .skipped(.unreadable) }) {
                Text("To let HD Janitor read what it could not: \(FullDiskAccessButton.instructions) Then scan again.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                if results.contains(where: { $0.outcome == .skipped(.unreadable) }) { FullDiskAccessButton() }
                Spacer()
                if movedCount > 0 { Button("Open Trash", action: model.openTrash) }
                Button("Done") { model.pendingMove = nil }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}
