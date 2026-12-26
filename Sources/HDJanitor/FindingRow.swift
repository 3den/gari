import Foundation
import HDJanitorCore

/// A finding with its display text and sort keys worked out once, not on every redraw.
struct FindingRow: Identifiable, Equatable {
    let finding: Finding
    let name: String
    let location: String
    let category: String
    let risk: String
    let riskRank: Int
    /// `distantPast` when the finding has no date, so that the column still sorts.
    let lastUsed: Date

    var id: String { finding.id }
    var size: Int64 { finding.size }
    var reason: String { finding.reason }
    var help: String { finding.details.map { reason + "\n" + $0 } ?? reason }

    init(_ finding: Finding) {
        self.finding = finding
        if let url = finding.app?.url ?? (finding.items.count == 1 ? finding.items.first?.url : nil) {
            // An app's row keeps the app's name, whatever goes with it.
            let others = finding.items.count - 1
            name = sanitized(url.lastPathComponent) + (others > 0 ? " (and \(others.formatted()) \(others == 1 ? "item" : "items"))" : "")
            location = displayPath(url.deletingLastPathComponent())
        } else {
            let count = finding.items.count.formatted()
            let first = finding.items.first?.url.lastPathComponent ?? ""
            name = switch finding.category {
            case .leftover: "\(sanitized(LeftoverDetector.bundleID(of: first) ?? first)) (\(count) items)"
            case .duplicate: "\(sanitized(first)) (\(count) copies)"
            default: "\(count) files"
            }
            location = displayPath(finding.location)
        }
        category = finding.category.title
        risk = finding.risk.title
        riskRank = RiskTier.allCases.firstIndex(of: finding.risk) ?? 0
        lastUsed = finding.lastUsed ?? .distantPast
    }
}
