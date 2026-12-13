import SwiftUI

/// Paths in a list that scrolls once it is longer than a few lines.
struct PathList: View {
    let lines: [String]

    var body: some View {
        List(lines, id: \.self) { line in
            Text(line)
                .truncationMode(.middle)
                .help(line)
        }
        .frame(height: min(CGFloat(lines.count) * 24 + 16, 140))
    }
}
