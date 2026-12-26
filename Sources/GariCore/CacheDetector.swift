import Foundation

/// Reports caches and logs from the location table, whatever their age.
public struct CacheDetector: Detector {
    public let id = "caches"
    public let title = "Caches"
    let locations: [CacheLocation]
    let protected: ProtectedLocations?

    /// `protected` defaults to the standard tables for the scanned home folder.
    public init(locations: [CacheLocation] = CacheLocation.standard(), protected: ProtectedLocations? = nil) {
        self.locations = locations
        self.protected = protected
    }

    public func scan(_ context: ScanContext) async {
        let home = context.home
        let scope = context.options.scope
        var rows = locations.map { (path: $0.resolved(home: home), row: $0) }
        // In admin mode, another user's home is read for its own cache and log locations, and nothing else.
        if context.helper != nil {
            let perUser = locations.filter { !$0.path.hasPrefix("/") }
            for other in (protected ?? .standard(home: home)).otherHomes() {
                rows += perUser.map { (path: $0.resolved(home: other), row: $0) }
            }
        }
        func isInScope(_ path: String) -> Bool {
            scope.contains(path, home: home, applications: context.applications)
        }
        // A row of its own inside another cache is the more specific one, so the outer cache leaves it out.
        let owned = Set(rows.filter { !$0.row.eachEntry }.map(\.path))

        var targets: [String: CacheLocation] = [:]
        for (path, row) in rows where !row.eachEntry && isInScope(path) { targets[path] = row }
        for (path, row) in rows where row.eachEntry {
            // A picked folder can itself be one entry of a cache folder.
            let found = isInScope(path) ? entries(of: path, context: context) : scope.roots(home: home).filter { split($0).parent == path }
            for entry in found where targets[entry] == nil { targets[entry] = row }
        }
        // A cache of an uninstalled app, or of an unused one, is listed with the rest of that app's data.
        for item in await context.items(reportedBy: ["leftovers", "apps"]) { targets[item.path] = nil }
        let remaining = targets

        await withDiscardingTaskGroup { group in
            for (path, row) in remaining {
                group.addTask {
                    var rules = context.walkRules()
                    rules.skip = { candidate, flags in
                        (candidate != path && owned.contains(candidate)) || ProtectedLocations.isRestricted(flags)
                    }
                    guard let item = await measure(path, rules: rules), !Task.isCancelled,
                          item.size >= context.options.cacheMinimum else { return }
                    let inWorktree = isInsideGitWorktree(path, home: home)
                    context.report(Finding(
                        id: "cache:" + path, category: .cache,
                        items: [FindingItem(url: URL(filePath: path), fingerprint: item.fingerprint)],
                        size: item.size, lastUsed: Date(nanoseconds: item.latestActivity),
                        risk: inWorktree ? .review : row.risk,
                        reason: inWorktree ? row.label + " inside a Git worktree" : row.label,
                        detector: id, needsAdmin: context.needsAdmin(path)))
                }
            }
        }
    }

    /// The visible files and folders directly inside a cache folder.
    private func entries(of path: String, context: ScanContext) -> [String] {
        var entries: [String] = []
        context.walkRules().entries(of: path) { entry in
            guard entry.kind == .file || entry.kind == .directory, entry.name.pointee != UInt8(ascii: ".") else { return }
            entries.append(path + "/" + String(cString: entry.name))
        }
        return entries
    }
}

/// True when the path or a folder above it, up to the home folder, holds `.git`.
func isInsideGitWorktree(_ path: String, home: String) -> Bool {
    var current = path
    while isInside(current, home), current != "/" {
        var info = stat()
        if lstat(current + "/.git", &info) == 0 { return true }
        current = split(current).parent
    }
    return false
}

extension Date {
    init(nanoseconds: Int64) {
        self.init(timeIntervalSince1970: Double(nanoseconds) / 1_000_000_000)
    }

    var nanoseconds: Int64 {
        Int64(timeIntervalSince1970 * 1_000_000_000)
    }
}
