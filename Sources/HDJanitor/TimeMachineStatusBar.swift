import SwiftUI

/// How much is excluded, what the selection would change, and what the section is doing.
struct TimeMachineStatusBar: View {
    @Environment(TimeMachineModel.self) private var model

    var body: some View {
        HStack {
            Text(summary)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Spacer()
            if model.isBusy {
                ProgressView()
                    .controlSize(.small)
                Text(model.isApplying ? "Changing exclusions…" : "Calculating sizes…")
                    .foregroundStyle(.secondary)
            } else if let result = model.result {
                Text(result)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var summary: String {
        var parts = ["\(size(model.excludedSize)) excluded in \(folders(model.excludedCount))."]
        if model.hasLoaded && !model.isBusy && model.suggested.isEmpty { parts.append("Nothing is left to suggest.") }
        let adding = model.checkedSuggestions
        if !adding.isEmpty { parts.append("Selection adds \(size(total(adding))) in \(folders(adding.count)).") }
        let removing = model.checkedExclusions
        if !removing.isEmpty { parts.append("Selection returns \(size(total(removing))) in \(folders(removing.count)) to backups.") }
        return parts.joined(separator: " ")
    }

    private func total(_ rows: [TimeMachineRow]) -> Int64 {
        rows.reduce(0) { $0 + ($1.size ?? 0) }
    }

    private func size(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }

    private func folders(_ count: Int) -> String {
        "\(count.formatted()) \(count == 1 ? "folder" : "folders")"
    }
}
