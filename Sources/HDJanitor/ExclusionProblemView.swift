import HDJanitorCore
import SwiftUI

/// Why the exclusions cannot be shown, and what the owner can do about it.
struct ExclusionProblemView: View {
    @Environment(TimeMachineModel.self) private var model
    let problem: ExclusionListError

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: problem == .noAccess ? "lock" : "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            if problem == .noAccess {
                FullDiskAccessButton()
                    .buttonStyle(.borderedProminent)
            }
            Button("Try Again", action: model.refresh)
                .disabled(model.isBusy)
        }
    }

    private var title: String {
        switch problem {
        case .noAccess: "Full Disk Access Needed"
        case .unreadable: "Exclusions Cannot Be Read"
        case .runningAsRoot: "Open HD Janitor from Your Own Account"
        }
    }

    private var message: String {
        switch problem {
        case .noAccess: "macOS lets only apps with Full Disk Access see and change what Time Machine excludes. \(FullDiskAccessButton.instructions)"
        case .unreadable: "Time Machine's settings file is not in the form HD Janitor expects. Nothing was changed."
        case .runningAsRoot: "HD Janitor does not run as root."
        }
    }
}
