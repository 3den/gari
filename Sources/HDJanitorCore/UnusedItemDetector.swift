import Foundation

/// Reports heavy folders and groups of files that nobody has used since the cutoff.
public struct UnusedItemDetector: Detector {
    public let id = "unused"
    public let title = "Unused items"
    let junkFolders: [JunkFolder]
    let cacheLocations: [CacheLocation]
    let protected: ProtectedLocations?

    /// `protected` defaults to the standard tables for the scanned home folder.
    public init(junkFolders: [JunkFolder] = JunkFolder.standard,
                cacheLocations: [CacheLocation] = CacheLocation.standard(),
                protected: ProtectedLocations? = nil) {
        self.junkFolders = junkFolders
        self.cacheLocations = cacheLocations
        self.protected = protected
    }

    public func scan(_ context: ScanContext) async {
        let home = context.home
        let scope = context.options.scope
        let protected = protected ?? .standard(home: home)
        let appFolders = [context.applications, home + "/Applications"]
        // The cache detector owns its locations, so each byte lands in at most one finding.
        // The unused-app detector reads the Applications folders, and reports apps and nothing else.
        let caches = cacheLocations.map { (path: $0.resolved(home: home), eachEntry: $0.eachEntry) }
        let launchFolders = launchItemFolders.resolved(home: home)
        let excluded = Set([home + "/Library", home + "/.Trash"] + appFolders + caches.map(\.path) + launchFolders)
        func isInScope(_ path: String) -> Bool {
            scope.contains(path, home: home, applications: context.applications)
        }
        /// A root the cache detector reports, as a location of its own or as one entry of a cache folder.
        func isCache(_ path: String) -> Bool {
            caches.contains { $0.path == path || ($0.eachEntry && $0.path == split(path).parent) }
        }

        var candidates: [String] = []
        for root in scope.roots(home: home) + junkFolders.map({ $0.resolved(home: home) })
        where isInScope(root) && !candidates.contains(root) {
            if isCache(root) || isInside(root, home + "/.Trash") || launchFolders.contains(root) { continue }
            if let refusal = protected.refusal(of: root) {
                context.note(root, refusal)
            } else if !appFolders.contains(where: { isInside(root, $0) }) {
                candidates.append(root)
            }
        }
        // Drop a root that another root's walk already reaches.
        func reaches(_ root: String, _ target: String) -> Bool {
            guard target != root, isInside(target, root) else { return false }
            var current = target
            while current != root {
                if excluded.contains(current) || protected.isNeverEntered(current, flags: 0) { return false }
                current = split(current).parent
            }
            return true
        }
        let roots = candidates.filter { root in !candidates.contains { reaches($0, root) } }

        // What an uninstalled app left behind, or what goes with an unused app, is listed as that.
        let leftovers = await context.items(reportedBy: ["leftovers", "apps"])
        let leftoverPaths = Set(leftovers.map(\.path))
        var rules = context.walkRules()
        rules.cutoff = context.cutoff.nanoseconds
        rules.skipFiles = Set(leftovers.map(\.fingerprint.inode))
        rules.skip = { path, flags in
            // In admin mode the cache detector reads what another user's home may list.
            if context.helper == nil && protected.isAnotherHome(path) { context.note(path, "Another user's home folder") }
            return excluded.contains(path) || leftoverPaths.contains(path) || protected.isNeverEntered(path, flags: flags)
        }
        for root in roots {
            guard let (info, listing) = rules.start(root), info.st_mode & S_IFMT == S_IFDIR else { continue }
            let pass = Pass(detector: self, context: context, protected: protected, roots: Set(candidates), device: info.st_dev,
                            skipFiles: rules.skipFiles)
            rules.finish = { tree, directory in pass.finish(&tree, directory) }
            _ = await walk(root, modified: info.st_mtimespec.nanoseconds, rules: rules, listing: listing)
        }
    }

    /// The rollup for one root: decides, folder by folder, what to report.
    private struct Pass: Sendable {
        let detector: UnusedItemDetector
        let context: ScanContext
        let protected: ProtectedLocations
        /// Every folder the scan starts from, walked or reached by the walk of another.
        let roots: Set<String>
        let device: Int32
        let skipFiles: Set<UInt64>

        var cutoff: Int64 { context.cutoff.nanoseconds }
        var minimum: Int64 { context.options.heavyItemMinimum }
        var days: Int { context.options.unusedAfterDays }

        func finish(_ tree: inout Subtree, _ directory: WalkedDirectory) {
            let neverWhole = roots.contains(directory.path) || protected.isNeverWhole(directory.path)
            // A wholly unused folder is left for the folder above to report, so only the topmost one is listed.
            if tree.complete && tree.latestActivity < cutoff && !neverWhole { return }
            if neverWhole { tree.complete = false }
            guard !Task.isCancelled else { return }

            for folder in directory.folders
            where folder.tree.complete && folder.tree.latestActivity < cutoff && folder.tree.size >= minimum {
                report(folder)
            }
            if directory.oldFileBytes >= minimum { reportFiles(in: directory) }
        }

        private func risk(_ path: String) -> RiskTier {
            isInside(path, context.home) ? .review : .caution
        }

        /// The label of the usual-junk folder that holds the path, as a prefix for the reason.
        private func label(_ path: String) -> String {
            let home = context.home
            let row = detector.junkFolders.first { isInside(path, $0.resolved(home: home)) }
            return row.map { $0.label + ". " } ?? ""
        }

        private func item(_ folder: WalkedFolder) -> FindingItem {
            FindingItem(url: URL(filePath: folder.path), fingerprint: Fingerprint(
                device: device, inode: folder.inode, size: folder.tree.allocated, modified: folder.tree.latestModification))
        }

        private func report(_ folder: WalkedFolder) {
            context.report(Finding(
                id: "unused:" + folder.path, category: .unusedFolder, items: [item(folder)], size: folder.tree.size,
                lastUsed: Date(nanoseconds: folder.tree.latestActivity), risk: risk(folder.path),
                reason: label(folder.path) + "Nothing inside was opened or changed in over \(days) days",
                detector: detector.id, needsAdmin: context.needsAdmin(folder.path)))
        }

        private func reportFiles(in directory: WalkedDirectory) {
            let files = oldFiles(in: directory, cutoff: cutoff, device: device, skipping: skipFiles, rules: context.walkRules())
            guard !files.isEmpty else { return }
            let prefix = directory.path == "/" ? "/" : directory.path + "/"
            let items = files.map { FindingItem(url: URL(filePath: prefix + $0.name), fingerprint: $0.fingerprint) }
            context.report(Finding(
                id: "unused:" + prefix + "*", category: .unusedFile, items: items, size: directory.oldFileBytes,
                lastUsed: files.map(\.activity).max().map(Date.init(nanoseconds:)), risk: risk(directory.path),
                // The row's name counts the files, which change when some are moved.
                reason: label(directory.path) + "Not opened or changed in over \(days) days",
                detector: detector.id, needsAdmin: items.contains { context.needsAdmin($0.url.path(percentEncoded: false)) }))
        }
    }
}
