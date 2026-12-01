import HDJanitorCore

extension FindingCategory {
    var title: String {
        switch self {
        case .cache: "Cache"
        case .unusedFile: "Unused Files"
        case .unusedFolder: "Unused Folder"
        case .unusedApp: "Unused App"
        case .leftover: "Leftover"
        case .duplicate: "Duplicate"
        case .malware: "Possible Malware"
        }
    }
}

extension RiskTier {
    var title: String {
        switch self {
        case .safe: "Safe"
        case .review: "Review"
        case .caution: "Caution"
        }
    }

    var explanation: String {
        switch self {
        case .safe: "A tool or the system recreates it when needed."
        case .review: "Probably unneeded, but unique to this Mac. Look before removing."
        case .caution: "Removing it could break software, or the finding is uncertain."
        }
    }
}

extension ScanRefusal {
    var message: String {
        switch self {
        case .runningAsRoot:
            "HD Janitor does not scan as root. Open it from your own account."
        case .notAFolder(let url):
            "\(displayPath(url)) is not a folder, or it no longer exists."
        case .notOnStartupDisk(let url):
            "\(displayPath(url)) is on another disk. HD Janitor scans only the startup disk."
        }
    }
}

extension BackupStatus {
    var title: String {
        switch self {
        case .included: "Backed Up"
        case .excluded: "Excluded"
        case .missing: "Not on Disk"
        case .unknown: "Unknown"
        }
    }

    var symbol: String {
        switch self {
        case .included: "externaldrive.badge.timemachine"
        case .excluded: "minus.circle"
        case .missing: "questionmark.folder"
        case .unknown: "questionmark.circle"
        }
    }

    var explanation: String {
        switch self {
        case .included: "Time Machine backs this folder up."
        case .excluded: "Time Machine leaves this folder out."
        case .missing: "Excluded by its path. There is no folder there now."
        case .unknown: "The check failed, so this folder cannot be picked. Refresh to check again."
        }
    }
}
