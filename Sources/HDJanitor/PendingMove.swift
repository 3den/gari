import Foundation
import HDJanitorCore

/// A move to the Trash that waits for the owner's yes, with what the confirmation shows.
struct PendingMove: Identifiable {
    struct Total: Identifiable {
        let risk: RiskTier
        let count: Int
        let size: Int64

        var id: RiskTier { risk }
    }

    let id = UUID()
    /// What moves once confirmed, whatever is checked later.
    let findings: [Finding]
    /// A count and a size for each risk tier that has a finding.
    let totals: [Total]
    /// The review findings by name.
    let review: [String]
    /// The caution findings by name. The move needs a second yes for them.
    let caution: [String]
    /// The items of the findings that need administrator rights, by name. They move through the helper.
    let needsAdmin: [String]
    /// Moving a launch item's file does not stop a job that is already loaded.
    let hasLaunchItem: Bool

    init(_ findings: [Finding], home: URL = .homeDirectory) {
        self.findings = findings
        totals = RiskTier.allCases.compactMap { risk in
            let found = findings.filter { $0.risk == risk }
            return found.isEmpty ? nil : Total(risk: risk, count: found.count, size: found.reduce(0) { $0 + $1.size })
        }
        func names(_ findings: [Finding]) -> [String] {
            findings.flatMap { finding -> [String] in
                // The folder that the items of a leftover, a duplicate, or an app share can be `~` or `/`, so each is named.
                if finding.category != .unusedFile {
                    return finding.items.map { displayPath($0.url, home: home) }
                }
                return ["\(displayPath(finding.location, home: home)): \(finding.items.count.formatted()) files"]
            }
        }
        review = names(findings.filter { $0.risk == .review })
        caution = names(findings.filter { $0.risk == .caution })
        needsAdmin = names(findings.filter(\.needsAdmin))
        hasLaunchItem = findings.contains { $0.items.contains { isLaunchItem($0.url, home: home) } }
    }

    var title: String {
        "Move \(findings.count.formatted()) \(findings.count == 1 ? "finding" : "findings") to the Trash?"
    }
}
