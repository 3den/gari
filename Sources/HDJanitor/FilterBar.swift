import HDJanitorCore
import SwiftUI

/// The category and risk filters, with a count for each category, the possible-malware count, and the total of what the table shows.
struct FilterBar: View {
    @Environment(ScanModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack {
            Picker("Category", selection: $model.filter) {
                Text("All (\(model.totalCount.formatted()))").tag(FindingCategory?.none)
                Divider()
                ForEach(FindingCategory.allCases) { category in
                    Text("\(category.title) (\((model.counts[category] ?? 0).formatted()))").tag(FindingCategory?.some(category))
                }
            }
            .fixedSize()

            Picker("Risk", selection: $model.riskFilter) {
                Text("All").tag(RiskTier?.none)
                Divider()
                ForEach(RiskTier.allCases, id: \.self) { risk in
                    Text(risk.title).tag(RiskTier?.some(risk))
                }
            }
            .fixedSize()

            // These findings are small, so the largest-first list buries them.
            if model.malwareCount > 0 {
                Button("\(model.malwareCount.formatted()) possible malware \(model.malwareCount == 1 ? "finding" : "findings")",
                       systemImage: "exclamationmark.triangle", action: model.showMalware)
                    .help("Show only the findings that may be malware")
            }

            Spacer()

            Text("\(model.visibleRows.count.formatted()) \(model.visibleRows.count == 1 ? "finding" : "findings"), \(model.visibleSize.formatted(.byteCount(style: .file)))")
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
