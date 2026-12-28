import Foundation

/// Locations a scan never enters, and folders it never reports as a whole.
public struct ProtectedLocations: Sendable {
    /// Never entered, whatever the scope.
    public var neverEntered: Set<String>
    /// Entered only for the named children: `/usr` for `local`, and `/Users` for the owner's own home and `Shared`.
    public var enteredOnlyFor: [String: Set<String>]
    /// Never reported as a whole. Their contents are reported instead.
    public var neverWhole: Set<String>
    /// The folders directly under these are never reported as a whole either.
    public var neverWholeChildrenOf: Set<String>
    /// The folder that holds every user's home.
    public var homesFolder: String

    public init(
        neverEntered: Set<String> = [], enteredOnlyFor: [String: Set<String>] = [:],
        neverWhole: Set<String> = [], neverWholeChildrenOf: Set<String> = [], homesFolder: String = "/Users"
    ) {
        self.neverEntered = neverEntered
        self.enteredOnlyFor = enteredOnlyFor
        self.neverWhole = neverWhole
        self.neverWholeChildrenOf = neverWholeChildrenOf
        self.homesFolder = homesFolder
    }

    public static let personalFolders = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public"]

    public static func standard(home: String) -> ProtectedLocations {
        // The folder under /Users that is, or leads to, the home folder.
        let ownHome = home.split(separator: "/").dropFirst().prefix(1).map(String.init)
        return ProtectedLocations(
            // Skipping /System also keeps /System/Volumes/Data, the same files as /Users, from being counted twice.
            neverEntered: [
                "/System", "/bin", "/sbin", "/dev", "/Volumes", "/private/var/db", "/private/var/vm",
                "/.vol", "/.nofollow", "/.resolve",
            ],
            // Another user's home stays closed even where its permissions would let this user in.
            enteredOnlyFor: ["/usr": ["local"], "/Users": Set(ownHome + ["Shared"])],
            neverWhole: Set(
                ["/", home, home + "/Applications", "/Applications", "/Users", "/Users/Shared", "/opt",
                 "/private", "/private/var", "/private/tmp", "/Library", "/usr", "/usr/local"]
                    + personalFolders.map { home + "/" + $0 }
            ),
            neverWholeChildrenOf: ["/Library", "/usr/local"]
        )
    }

    /// Whether the scan skips this entry. `flags` are its BSD file flags.
    public func isNeverEntered(_ path: String, flags: UInt32) -> Bool {
        if neverEntered.contains(path) { return true }
        if enteredOnlyFor[path] != nil { return false }
        if Self.isRestricted(flags) { return true }
        let (parent, name) = split(path)
        if let allowed = enteredOnlyFor[parent] { return !allowed.contains(name) }
        return false
    }

    /// Whether the path is another user's home folder, which the scan notes.
    public func isAnotherHome(_ path: String) -> Bool {
        split(path).parent == homesFolder && isNeverEntered(path, flags: 0)
    }

    /// Whether the path is, or lies inside, a location the scan never enters. Reads the file flags on the way up.
    public func covers(_ path: String) -> Bool {
        var current = path
        while true {
            var info = stat()
            let flags = lstat(current, &info) == 0 ? info.st_flags : 0
            if isNeverEntered(current, flags: flags) { return true }
            let parent = split(current).parent
            if parent == current { return false }
            current = parent
        }
    }

    public func isNeverWhole(_ path: String) -> Bool {
        neverWhole.contains(path) || neverWholeChildrenOf.contains(split(path).parent)
    }

    /// System support folders and the installed helper stay out of scans and moves in either mode.
    public static let systemSupport = [
        "Extensions", "SystemExtensions", "DriverExtensions", "StagedExtensions", "StagedDriverExtensions", "KernelCollections",
        "Filesystems", "Security", "DirectoryServices", "OpenDirectory", "Keychains", "Preferences", "Frameworks", "Components",
        "Audio", "CoreMediaIO", "Printers", "Image Capture", "Input Methods", "Keyboard Layouts",
    ].map { "/Library/" + $0 } + [HelperTrust.installedPath]

    public static func isNeverListed(_ path: String) -> Bool {
        systemSupport.contains { isInside(path, $0) }
    }

    /// The other users' homes, which admin mode enters for their cache and log locations alone.
    public func otherHomes() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: homesFolder)) ?? []).map { homesFolder + "/" + $0 }
            .filter { isAnotherHome($0) && DiskScanner.device(of: $0) != nil }
    }

    /// Whether the path lies in a per-user cache or log location of another user's home, the only part of it that admin
    /// mode reads and lists. A folder whose every entry is a cache counts only for its entries, unless `orItsFolder`.
    public func isInOtherUsersCache(_ path: String, orItsFolder: Bool) -> Bool {
        guard path.hasPrefix(homesFolder + "/") else { return false }
        let name = path.dropFirst(homesFolder.count + 1).prefix { $0 != "/" }
        let home = homesFolder + "/" + name
        guard !name.isEmpty, isAnotherHome(home) else { return false }
        return CacheLocation.standard().contains { row in
            let location = row.resolved(home: home)
            return !row.path.hasPrefix("/") && (row.eachEntry && !orItsFolder ? path.hasPrefix(location + "/") : isInside(path, location))
        }
    }

    /// System Integrity Protection marks what it guards with this flag.
    public static func isRestricted(_ flags: UInt32) -> Bool {
        flags & UInt32(SF_RESTRICTED) != 0
    }
}

func split(_ path: String) -> (parent: String, name: String) {
    guard let slash = path.lastIndex(of: "/"), path != "/" else { return ("/", "") }
    let parent = path[..<slash]
    return (parent.isEmpty ? "/" : String(parent), String(path[path.index(after: slash)...]))
}
