import HDJanitorCore
import SwiftUI

/// The category filter, with a count for each category, and the total of what the table shows.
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

            Spacer()

            Text("\(model.visibleRows.count.formatted()) \(model.visibleRows.count == 1 ? "finding" : "findings"), \(model.visibleSize.formatted(.byteCount(style: .file)))")
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
