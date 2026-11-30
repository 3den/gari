import HDJanitorCore
import SwiftUI

/// The risk tier as text, with a color that reinforces it.
struct RiskLabel: View {
    let risk: RiskTier

    var body: some View {
        Text(risk.title)
            .foregroundStyle(color)
            .help(risk.explanation)
    }

    private var color: Color {
        switch risk {
        case .safe: .green
        case .review: .orange
        case .caution: .red
        }
    }
}
