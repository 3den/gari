import Foundation

/// Reports data of apps that are no longer installed, with the launch items that name it, and launch items whose
/// program is gone.
public struct LeftoverDetector: Detector {
    public let id = "leftovers"
    public let title = "Leftovers"
    let dataFolders: [String]
    let launchFolders: [String]
    let spotlightIDs: @Sendable () -> Set<String>

    public init(dataFolders: [String] = appDataFolders, launchFolders: [String] = launchItemFolders,
                spotlightIDs: @escaping @Sendable () -> Set<String> = spotlightBundleIDs) {
        self.dataFolders = dataFolders
        self.launchFolders = launchFolders
        self.spotlightIDs = spotlightIDs
    }

    /// The bundle ID in the name of an entry, without the endings, the team ID, and the group prefix that macOS adds to it.
    /// A name of fewer than three parts is not an ID: `zoom.us` and `default.store` belong to installed software.
    public static func bundleID(of name: String) -> String? {
        var name = name
        for ending in [".plist", ".savedState", ".binarycookies"] where name.hasSuffix(ending) { name.removeLast(ending.count) }
        // A team ID is ten capitals and digits, as in `EQHXZ8M8AV.group.com.google.drivefs`.
        name = String(name.trimmingPrefix(#/[A-Z0-9]{10}\./#))
        for prefix in ["group.", "systemgroup."] where name.hasPrefix(prefix) { name.removeFirst(prefix.count) }
        let isID = name.wholeMatch(of: #/[A-Za-z][A-Za-z0-9-]+(?:\.[A-Za-z0-9_-]+){2,}/#) != nil
        return isID ? name : nil
    }

    public func scan(_ context: ScanContext) async {
        let home = context.home
        func inScope(_ folders: [String]) -> [String] {
            folders.resolved(home: home).filter { context.options.scope.contains($0, home: home, applications: context.applications) }
        }

        // The same ID in lower case collects every location of it.
        var data: [String: [String]] = [:]
        let folders = inScope(dataFolders)
        if !folders.isEmpty {
            var installed = spotlightIDs()
            for folder in [context.applications, home + "/Applications"] {
                installed.formUnion(bundleIDs(inAppsOf: folder, context: context))
            }
            // Without a single known app, every entry would look like a leftover.
            if !installed.isEmpty {
                for entry in appDataEntries(in: folders, context: context) where coveringID(of: entry.id, among: installed) == nil {
                    data[entry.id, default: []].append(entry.path)
                }
            }
        }
        var programs: [String: (item: String, program: String)] = [:]
        var starters: [String: [String]] = [:]
        // A launch item that may be malware is listed as that.
        for item in LaunchItem.all(in: inScope(launchFolders), rules: context.walkRules()) where item.indicator(home: home) == nil {
            if let program = item.missingProgram {
                let name = split(item.path).name
                programs[(Self.bundleID(of: name) ?? item.path).lowercased()] = (item.path, program)
            } else if let key = data.keys.sorted().first(where: { data[$0]!.contains(where: item.names) }) {
                // It runs from this data, so it goes with the data and does not hold it back as in use.
                starters[key, default: []].append(item.path)
            }
        }

        // Its own set: an ID that turns out to be in use must not take the bytes of a linked file from other findings.
        var rules = context.walkRules()
        rules.links = HardLinks()
        rules.skip = { _, flags in ProtectedLocations.isRestricted(flags) }
        await withDiscardingTaskGroup { [rules, data, programs, starters] group in
            for key in Set(data.keys).union(programs.keys) {
                group.addTask {
                    await report(key, data: data[key] ?? [], starters: starters[key] ?? [], launchItem: programs[key],
                                 context: context, rules: rules)
                }
            }
        }
    }

    private func report(_ key: String, data: [String], starters: [String], launchItem: (item: String, program: String)?,
                        context: ScanContext, rules: WalkRules) async {
        var measured: [(path: String, item: WalkedItem)] = []
        for path in data {
            if let item = await measure(path, rules: rules) { measured.append((path, item)) }
        }
        // One location that is in use, or could not be read, means the ID may still be in use.
        let isUnused = measured.count == data.count
            && measured.allSatisfy { $0.item.complete && $0.item.latestActivity < context.cutoff.nanoseconds }
        if !isUnused { measured = [] }

        var reasons: [String] = []
        if !measured.isEmpty {
            reasons.append("No installed app has this bundle ID, and nothing was used in over \(context.options.unusedAfterDays) days")
            let before = measured.count
            for path in starters {
                if let item = await measure(path, rules: rules) { measured.append((path, item)) }
            }
            if measured.count > before { reasons.append("A launch item that names it goes with it") }
        }
        if let launchItem, let item = await measure(launchItem.item, rules: rules) {
            measured.append((launchItem.item, item))
            reasons.append("Launch item whose program is gone: "
                + displayPath(URL(filePath: launchItem.program), home: URL(filePath: context.home)))
        }
        // Many entries are empty folders, which free nothing.
        let size = measured.reduce(0) { $0 + $1.item.size }
        guard size > 0, !Task.isCancelled else { return }
        measured.sort { $0.path < $1.path }
        context.report(Finding(
            id: "leftover:" + key, category: .leftover,
            items: measured.map { FindingItem(url: URL(filePath: $0.path), fingerprint: $0.item.fingerprint) },
            related: launchItem.map { [URL(filePath: $0.program)] } ?? [],
            size: size,
            lastUsed: measured.map(\.item.latestActivity).max().map(Date.init(nanoseconds:)),
            risk: measured.allSatisfy { isInside($0.path, context.home) } ? .review : .caution,
            reason: reasons.joined(separator: ". "), detector: id,
            needsAdmin: measured.contains { context.needsAdmin($0.path) }))
    }
}
