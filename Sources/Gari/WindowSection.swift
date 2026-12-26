import SwiftUI

/// What the window shows, chosen in the sidebar.
enum WindowSection: String, CaseIterable, Identifiable {
    case findings, timeMachine

    var id: Self { self }

    var title: String {
        switch self {
        case .findings: "Findings"
        case .timeMachine: "Time Machine"
        }
    }

    var symbol: String {
        switch self {
        case .findings: "internaldrive"
        case .timeMachine: "clock.arrow.circlepath"
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .findings: "1"
        case .timeMachine: "2"
        }
    }
}
