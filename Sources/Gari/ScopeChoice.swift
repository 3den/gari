import Foundation

/// The scope control's choices. `folders` scans what the owner picked.
enum ScopeChoice: String, CaseIterable, Identifiable {
    case quick, home, entireDisk, folders

    var id: Self { self }

    var title: String {
        switch self {
        case .quick: "Quick"
        case .home: "Home"
        case .entireDisk: "Entire Disk"
        case .folders: "Folders"
        }
    }

    var explanation: String {
        switch self {
        case .quick: "Checks the places that usually collect junk: caches, logs, Downloads, device backups, apps, the data removed apps left behind, and launch items."
        case .home: "Checks your home folder and your apps. Most of your Library folder and the Trash are left out."
        case .entireDisk: "Checks the startup disk. This takes a while. macOS system files, most of your Library folder, and the Trash are left out."
        case .folders: "Checks only the folders you choose."
        }
    }
}
