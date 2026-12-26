import Foundation

/// The date Spotlight recorded for the last time an app was opened.
public func spotlightLastUsed(_ app: URL) -> Date? {
    // For an item Spotlight has not indexed, it answers with the modification date and has no use count.
    guard let item = NSMetadataItem(url: app), item.value(forAttribute: "kMDItemUseCount") != nil else { return nil }
    return item.value(forAttribute: NSMetadataItemLastUsedDateKey) as? Date
}

/// Reports apps that nobody has opened since the cutoff, each with its unused data and the launch items that name it.
public struct UnusedAppDetector: Detector {
    public let id = "apps"
    public let title = "Unused apps"
    let dataFolders: [String]
    let launchFolders: [String]
    let protected: ProtectedLocations?
    let appLastUsed: @Sendable (URL) -> Date?
    let spotlightIDs: @Sendable () -> Set<String>

    /// `protected` defaults to the standard tables for the scanned home folder.
    public init(dataFolders: [String] = appDataFolders, launchFolders: [String] = launchItemFolders,
                protected: ProtectedLocations? = nil, appLastUsed: @escaping @Sendable (URL) -> Date? = spotlightLastUsed,
                spotlightIDs: @escaping @Sendable () -> Set<String> = spotlightBundleIDs) {
        self.dataFolders = dataFolders
        self.launchFolders = launchFolders
        self.protected = protected
        self.appLastUsed = appLastUsed
        self.spotlightIDs = spotlightIDs
    }

    private typealias App = (path: String, lastUsed: Date, item: WalkedItem)

    /// What the apps of one scan are matched against.
    private struct Belongings {
        /// One ID for each app in the Applications folders.
        var apps: [String]
        /// Those and the IDs in Spotlight's index.
        var installed: Set<String>
        var data: [(id: String, path: String)]
        var launchItems: [LaunchItem]
    }

    public func scan(_ context: ScanContext) async {
        let home = context.home
        let scope = context.options.scope
        let protected = protected ?? .standard(home: home)
        let appFolders = [context.applications, home + "/Applications"]
        func inScope(_ paths: [String]) -> [String] {
            paths.filter { scope.contains($0, home: home, applications: context.applications) }
        }
        // A chosen folder inside an Applications folder is read on its own.
        let roots = outermost(inScope(appFolders) + scope.roots(home: home).filter { root in
            appFolders.contains { isInside(root, $0) } && protected.refusal(of: root) == nil
        })

        var rules = context.walkRules()
        rules.skip = { path, flags in protected.isNeverEntered(path, flags: flags) }
        var apps: [App] = []
        for root in roots { apps += await unusedApps(in: root, depth: 0, context: context, rules: rules) }
        guard !apps.isEmpty, !Task.isCancelled else { return }

        let ids = appFolders.flatMap { bundleIDs(inAppsOf: $0, context: context) }
        let belongings = Belongings(
            apps: ids, installed: spotlightIDs().union(ids),
            data: appDataEntries(in: inScope(dataFolders.resolved(home: home)), context: context),
            // One whose program is gone is a leftover, and one that may be malware is listed as that.
            launchItems: LaunchItem.all(in: inScope(launchFolders.resolved(home: home)), rules: context.walkRules())
                .filter { $0.missingProgram == nil && $0.indicator(home: home) == nil })
        // Measured as the move measures it. Its own set, so that data which stays takes no linked file's bytes from other findings.
        var dataRules = context.walkRules()
        dataRules.links = HardLinks()
        dataRules.skip = { _, flags in ProtectedLocations.isRestricted(flags) }
        for app in apps where !Task.isCancelled {
            await report(app, belongings: belongings, context: context, rules: dataRules)
        }
    }

    /// The unused apps in an Applications folder and the folders inside it.
    /// Spotlight is asked first, so only an app that will be reported is sized.
    private func unusedApps(in folder: String, depth: Int, context: ScanContext, rules: WalkRules) async -> [App] {
        var candidates: [String] = []
        var folders: [String] = []
        let cutoff = context.cutoff.nanoseconds
        rules.entries(of: folder) { entry in
            guard entry.kind == .directory, !entry.isMountPoint, !entry.isPlaceholder else { return }
            let name = String(cString: entry.name)
            guard !rules.skip(folder + "/" + name, entry.flags) else { return }
            if name.lowercased().hasSuffix(".app") {
                // A recently installed or updated app is left alone.
                if entry.modified < cutoff { candidates.append(folder + "/" + name) }
            } else if !isPackage(name: name) {
                folders.append(folder + "/" + name)
            }
        }

        var apps: [App] = []
        for app in candidates where !Task.isCancelled {
            // An app Spotlight has no date for is left alone too.
            guard let lastUsed = appLastUsed(URL(filePath: app)), lastUsed < context.cutoff,
                  let item = await measure(app, rules: rules), !Task.isCancelled,
                  // An app that updates itself changes inside its bundle, not the bundle folder's own date.
                  item.fingerprint.modified < cutoff, item.size >= context.options.heavyItemMinimum else { continue }
            apps.append((app, lastUsed, item))
        }
        if depth < 2 {
            for folder in folders { apps += await unusedApps(in: folder, depth: depth + 1, context: context, rules: rules) }
        }
        return apps
    }

    /// Reports the app with what goes to the Trash with it: its data, and the launch items that name it.
    private func report(_ app: App, belongings: Belongings, context: ScanContext, rules: WalkRules) async {
        var joined: [(path: String, item: WalkedItem)] = []
        var staying = 0
        // Two apps with one ID share their data, so it goes with neither.
        if let id = bundleID(ofApp: app.path), belongings.apps.filter({ $0 == id }).count == 1 {
            for entry in belongings.data where coveringID(of: entry.id, among: belongings.installed) == id {
                // Only what the move can check and take: read in full, unused as long as the app, and the owner's to move.
                if let item = await measure(entry.path, rules: rules), item.complete,
                   item.latestActivity < context.cutoff.nanoseconds, !context.needsAdmin(entry.path) {
                    joined.append((entry.path, item))
                } else {
                    staying += 1
                }
            }
        }
        // A launch item that stays keeps the app in use, and so off the list.
        for launchItem in belongings.launchItems where launchItem.names(app.path) && !context.needsAdmin(launchItem.path) {
            if let item = await measure(launchItem.path, rules: rules) { joined.append((launchItem.path, item)) }
        }
        guard !Task.isCancelled else { return }
        joined.sort { $0.path < $1.path }

        var reason = "Not opened in over \(context.options.unusedAfterDays) days, according to Spotlight"
        if staying > 0 {
            reason += ". \(staying) of its data \(staying == 1 ? "entries stays" : "entries stay"): used since, not readable in full, or an administrator's to move"
        }
        // The app comes first. The move takes the rest only after it.
        context.report(Finding(
            id: "unused:" + app.path, category: .unusedApp,
            items: ([(app.path, app.item)] + joined).map { FindingItem(url: URL(filePath: $0.0), fingerprint: $0.1.fingerprint) },
            size: app.item.size + joined.reduce(0) { $0 + $1.item.size },
            lastUsed: app.lastUsed, risk: .caution, reason: reason,
            detector: id, needsAdmin: context.needsAdmin(app.path)))
    }
}
