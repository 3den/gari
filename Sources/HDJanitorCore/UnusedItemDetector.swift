import Foundation

/// The date Spotlight recorded for the last time an app was opened.
public func spotlightLastUsed(_ app: URL) -> Date? {
    // For an item Spotlight has not indexed, it answers with the modification date and has no use count.
    guard let item = NSMetadataItem(url: app), item.value(forAttribute: "kMDItemUseCount") != nil else { return nil }
    return item.value(forAttribute: NSMetadataItemLastUsedDateKey) as? Date
}

/// Reports heavy folders, groups of files, and apps that nobody has used since the cutoff.
public struct UnusedItemDetector: Detector {
    public let id = "unused"
    public let title = "Unused items"
    let junkFolders: [JunkFolder]
    let cacheLocations: [CacheLocation]
    let protected: ProtectedLocations?
    let appLastUsed: @Sendable (URL) -> Date?

    /// `protected` defaults to the standard tables for the scanned home folder.
    public init(junkFolders: [JunkFolder] = JunkFolder.standard,
                cacheLocations: [CacheLocation] = CacheLocation.standard(),
                protected: ProtectedLocations? = nil,
                appLastUsed: @escaping @Sendable (URL) -> Date? = spotlightLastUsed) {
        self.junkFolders = junkFolders
        self.cacheLocations = cacheLocations
        self.protected = protected
        self.appLastUsed = appLastUsed
    }

    public func scan(_ context: ScanContext) async {
        let home = context.home
        let scope = context.options.scope
        let protected = protected ?? .standard(home: home)
        let appFolders = [context.applications, home + "/Applications"]
        // The cache detector owns its locations, so each byte lands in at most one finding.
        // Applications folders get their own pass, which reports apps and nothing else.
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
        var appRoots = appFolders.filter(isInScope)
        for root in scope.roots(home: home) + junkFolders.map({ $0.resolved(home: home) })
        where isInScope(root) && !candidates.contains(root) && !appRoots.contains(root) {
            if isCache(root) || isInside(root, home + "/.Trash") || launchFolders.contains(root) { continue }
            if let refusal = protected.refusal(of: root) {
                context.note(root, refusal)
            } else if appFolders.contains(where: { isInside(root, $0) }) {
                appRoots.append(root)
            } else {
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

        // What an uninstalled app left behind is listed as that.
        let leftovers = await context.items(reportedBy: ["leftovers"])
        let leftoverPaths = Set(leftovers.map(\.path))
        var rules = context.walkRules()
        rules.cutoff = context.cutoff.nanoseconds
        rules.skipFiles = Set(leftovers.map(\.fingerprint.inode))
        rules.skip = { path, flags in
            if protected.isAnotherHome(path) { context.note(path, "Another user's home folder") }
            return excluded.contains(path) || leftoverPaths.contains(path) || protected.isNeverEntered(path, flags: flags)
        }
        for root in roots {
            guard let info = rules.start(root), info.st_mode & S_IFMT == S_IFDIR else { continue }
            let pass = Pass(detector: self, context: context, protected: protected, roots: Set(candidates), device: info.st_dev,
                            skipFiles: rules.skipFiles)
            rules.finish = { tree, directory in pass.finish(&tree, directory) }
            _ = await walk(root, modified: info.st_mtimespec.nanoseconds, rules: rules)
        }

        var appRules = context.walkRules()
        appRules.skip = { path, flags in protected.isNeverEntered(path, flags: flags) }
        for root in appRoots where !appRoots.contains(where: { $0 != root && isInside(root, $0) }) {
            await reportApps(in: root, depth: 0, context: context, rules: appRules)
        }
    }

    /// Reports the unused apps in an Applications folder and the folders inside it.
    /// Spotlight is asked first, so only an app that will be reported is sized.
    private func reportApps(in folder: String, depth: Int, context: ScanContext, rules: WalkRules) async {
        var apps: [String] = []
        var folders: [String] = []
        let cutoff = context.cutoff.nanoseconds
        rules.entries(of: folder) { entry in
            guard entry.kind == .directory, !entry.isMountPoint, !entry.isPlaceholder else { return }
            let name = String(cString: entry.name)
            guard !rules.skip(folder + "/" + name, entry.flags) else { return }
            if name.lowercased().hasSuffix(".app") {
                // A recently installed or updated app is left alone.
                if entry.modified < cutoff { apps.append(folder + "/" + name) }
            } else if !isPackage(name: name) {
                folders.append(folder + "/" + name)
            }
        }

        for app in apps where !Task.isCancelled {
            // An app Spotlight has no date for is left alone too.
            guard let lastUsed = appLastUsed(URL(filePath: app)), lastUsed < context.cutoff,
                  let item = await measure(app, rules: rules), !Task.isCancelled,
                  // An app that updates itself changes inside its bundle, not the bundle folder's own date.
                  item.fingerprint.modified < cutoff, item.size >= context.options.heavyItemMinimum else { continue }
            context.report(Finding(
                id: "unused:" + app, category: .unusedApp,
                items: [FindingItem(url: URL(filePath: app), fingerprint: item.fingerprint)], size: item.size,
                lastUsed: lastUsed, risk: .caution,
                reason: "Not opened in over \(context.options.unusedAfterDays) days, according to Spotlight",
                detector: id, needsAdmin: context.needsAdmin(app)))
        }
        if depth < 2 {
            for folder in folders { await reportApps(in: folder, depth: depth + 1, context: context, rules: rules) }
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
            let files = oldFiles(in: directory.path, cutoff: cutoff, device: device, skipping: skipFiles)
            guard !files.isEmpty else { return }
            let prefix = directory.path == "/" ? "/" : directory.path + "/"
            let items = files.map { FindingItem(url: URL(filePath: prefix + $0.name), fingerprint: $0.fingerprint) }
            context.report(Finding(
                id: "unused:" + prefix + "*", category: .unusedFile, items: items, size: directory.oldFileBytes,
                lastUsed: files.map(\.activity).max().map(Date.init(nanoseconds:)), risk: risk(directory.path),
                reason: label(directory.path)
                    + "\(files.count) \(files.count == 1 ? "file" : "files") not opened or changed in over \(days) days",
                detector: detector.id, needsAdmin: items.contains { context.needsAdmin($0.url.path(percentEncoded: false)) }))
        }
    }
}
