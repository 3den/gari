import Darwin

/// Locations a scan never enters, and folders it never reports as a whole.
public struct ProtectedLocations: Sendable {
    /// Never entered, whatever the scope.
    public var neverEntered: Set<String>
    /// Entered only for the named children: `/usr` for `local`.
    public var enteredOnlyFor: [String: Set<String>]
    /// Never reported as a whole. Their contents are reported instead.
    public var neverWhole: Set<String>
    /// The folders directly under these are never reported as a whole either.
    public var neverWholeChildrenOf: Set<String>

    public init(
        neverEntered: Set<String> = [], enteredOnlyFor: [String: Set<String>] = [:],
        neverWhole: Set<String> = [], neverWholeChildrenOf: Set<String> = []
    ) {
        self.neverEntered = neverEntered
        self.enteredOnlyFor = enteredOnlyFor
        self.neverWhole = neverWhole
        self.neverWholeChildrenOf = neverWholeChildrenOf
    }

    public static let personalFolders = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public"]

    public static func standard(home: String) -> ProtectedLocations {
        ProtectedLocations(
            // Skipping /System also keeps /System/Volumes/Data, the same files as /Users, from being counted twice.
            neverEntered: [
                "/System", "/bin", "/sbin", "/dev", "/Volumes", "/private/var/db", "/private/var/vm",
                "/.vol", "/.nofollow", "/.resolve",
            ],
            enteredOnlyFor: ["/usr": ["local"]],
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

    /// Whether the path is, or lies inside, a location the scan never enters.
    public func covers(_ path: String) -> Bool {
        var current = path
        while true {
            if isNeverEntered(current, flags: 0) { return true }
            let parent = split(current).parent
            if parent == current { return false }
            current = parent
        }
    }

    public func isNeverWhole(_ path: String) -> Bool {
        neverWhole.contains(path) || neverWholeChildrenOf.contains(split(path).parent)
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
