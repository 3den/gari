import SwiftUI

/// A group of paths in the confirmation's shared scroll view.
struct PathList: View {
    let title: String
    let lines: [String]

    var body: some View {
        if !lines.isEmpty {
            LazyVStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.headline)
                ForEach(lines.indices, id: \.self) { index in
                    Text(lines[index])
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 6)
        }
    }
}
