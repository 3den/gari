import SwiftUI

struct LastUsedText: View {
    let date: Date?

    var body: some View {
        Text(date.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "Unknown")
            .foregroundStyle(date == nil ? .secondary : .primary)
    }
}
