import Foundation

/// Reports caches and logs from the location table, whatever their age.
public struct CacheDetector: Detector {
    public let id = "caches"
    public let title = "Caches"
    let locations: [CacheLocation]

    public init(locations: [CacheLocation] = CacheLocation.standard()) {
        self.locations = locations
    }

    public func scan(_ context: ScanContext) async {
        let home = context.home
        let rows = locations.map { (path: $0.resolved(home: home), row: $0) }
            .filter { context.options.scope.contains($0.path, home: home, applications: context.applications) }
        // A row of its own inside another cache is the more specific one, so the outer cache leaves it out.
        let owned = Set(rows.filter { !$0.row.eachEntry }.map(\.path))

        var targets: [String: CacheLocation] = [:]
        for (path, row) in rows where !row.eachEntry { targets[path] = row }
        for (path, row) in rows where row.eachEntry {
            for name in entryNames(of: path, context: context) where targets[path + "/" + name] == nil {
                targets[path + "/" + name] = row
            }
        }

        await withDiscardingTaskGroup { group in
            for (path, row) in targets {
                group.addTask {
                    var rules = context.walkRules()
                    rules.skip = { candidate, _ in candidate != path && owned.contains(candidate) }
                    guard let item = await measure(path, rules: rules), !Task.isCancelled,
                          item.fingerprint.size >= context.options.cacheMinimum else { return }
                    let inWorktree = isInsideGitWorktree(path, home: home)
                    context.report(Finding(
                        id: "cache:" + path, category: .cache,
                        items: [FindingItem(url: URL(filePath: path), fingerprint: item.fingerprint)],
                        size: item.fingerprint.size, lastUsed: Date(nanoseconds: item.latestActivity),
                        risk: inWorktree ? .review : row.risk,
                        reason: inWorktree ? row.label + " inside a Git worktree" : row.label,
                        detector: id, needsAdmin: context.needsAdmin(path)))
                }
            }
        }
    }

    /// The visible files and folders directly inside a cache base.
    private func entryNames(of path: String, context: ScanContext) -> [String] {
        let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            if errno != ENOENT { context.note(path, String(cString: strerror(errno))) }
            return []
        }
        defer { close(descriptor) }
        var names: [String] = []
        let failure = readEntries(descriptor) { entry in
            guard entry.kind == .file || entry.kind == .directory, entry.name.pointee != UInt8(ascii: ".") else { return }
            names.append(String(cString: entry.name))
        }
        if failure != 0 { context.note(path, String(cString: strerror(failure))) }
        return names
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
