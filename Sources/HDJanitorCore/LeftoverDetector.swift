import Foundation

/// Reports data of apps that are no longer installed, with the launch items that name it, and launch items whose
/// program is gone or whose associated apps are absent.
public struct LeftoverDetector: Detector {
    public let id = "leftovers"
    public let title = "Leftovers"
    let dataFolders: [String]
    let launchFolders: [String]
    var observeOrphan: (@Sendable (LaunchItem, Bool) -> Void)?
    var libexec = "/usr/local/libexec"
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
        let launchItems = LaunchItem.all(in: inScope(launchFolders), rules: context.walkRules())
        var installed = Set<String>()
        if !folders.isEmpty || launchItems.contains(where: { !$0.associatedIDs.isEmpty }) {
            installed = spotlightIDs()
            for folder in [context.applications, home + "/Applications"] {
                installed.formUnion(bundleIDs(inAppsOf: folder, context: context))
            }
        }
        // Without a single known app, every entry would look like a leftover.
        if !installed.isEmpty {
            for entry in appDataEntries(in: folders, context: context) where coveringID(of: entry.id, among: installed) == nil {
                data[entry.id, default: []].append(entry.path)
            }
        }
        var programs: [String: (item: String, program: String)] = [:]
        var starters: [String: [String]] = [:]
        var orphans: [(item: LaunchItem, data: [String])] = []
        // Set aside associated data before applying the usual leftover rule, even for a job we must keep.
        let shared = Set(launchItems.filter { $0.associatedIDs.count > 1 }.flatMap { $0.associatedIDs.map { $0.lowercased() } })
        for item in launchItems where !Task.isCancelled {
            let indicator = item.indicator(home: home)
            if let program = item.missingProgram {
                guard indicator == nil else { continue }
                let name = split(item.path).name
                programs[(Self.bundleID(of: name) ?? item.path).lowercased()] = (item.path, program)
            } else if !item.associatedIDs.isEmpty {
                let ids = item.associatedIDs.map { $0.lowercased() }
                var entries = ids.flatMap { data.removeValue(forKey: $0) ?? [] }
                // A privileged helper can append its own suffix to the app ID.
                for key in data.keys where ids.contains(where: { key.hasPrefix($0 + ".") }) {
                    if let paths = data[key], paths.contains(where: item.names) {
                        entries += data.removeValue(forKey: key) ?? []
                    }
                }
                guard item.isOrphan(among: installed), let open = context.inUse?.open,
                      let program = item.arguments.first, program.hasPrefix("/"), !program.utf8.contains(0),
                      let info = context.walkRules().start(program, deep: false)?.info, info.st_mode & S_IFMT == S_IFREG else { continue }
                let file = FindingItem(url: URL(filePath: program), fingerprint: Fingerprint(file: info))
                let running = open.uses(file)
                observeOrphan?(item, running)
                guard !running, indicator == nil else { continue }
                if !shared.isDisjoint(with: ids) { entries = [] }
                if ids.count == 1, shared.isDisjoint(with: ids),
                   program.hasPrefix(libexec + "/"), URL(filePath: program).standardized.path(percentEncoded: false) == program,
                   context.options.scope.contains(program, home: home, applications: context.applications),
                   info.st_mode & 0o111 != 0, info.st_atimespec.nanoseconds < context.cutoff.nanoseconds,
                   !ProtectedLocations.standard(home: home).covers(program), !ProtectedLocations.isNeverListed(program) {
                    entries.append(program)
                }
                if entries.contains(where: { isInside(program, $0) }), !codeSigner(of: program, device: context.device).allowsRemoval {
                    entries.removeAll { isInside(program, $0) }
                }
                orphans.append((item, entries))
            }
        }
        for item in launchItems where item.associatedIDs.isEmpty && item.indicator(home: home) == nil && item.missingProgram == nil {
            if let key = data.keys.sorted().first(where: { data[$0]!.contains(where: item.names) }) {
                // It runs from this data, so it goes with the data and does not hold it back as in use.
                starters[key, default: []].append(item.path)
            }
        }

        // Its own set: an ID that turns out to be in use must not take the bytes of a linked file from other findings.
        var rules = context.walkRules()
        rules.links = HardLinks()
        rules.skip = { _, flags in ProtectedLocations.isRestricted(flags) }
        await withDiscardingTaskGroup { [rules, data, programs, starters] group in
            for (item, entries) in orphans {
                group.addTask {
                    await report(item.path, data: entries, starters: [], launchItem: nil, orphan: item, context: context, rules: rules)
                }
            }
            for key in Set(data.keys).union(programs.keys) {
                group.addTask {
                    await report(key, data: data[key] ?? [], starters: starters[key] ?? [], launchItem: programs[key],
                                 context: context, rules: rules)
                }
            }
        }
    }

    private func report(_ key: String, data: [String], starters: [String], launchItem: (item: String, program: String)?,
                        orphan: LaunchItem? = nil, context: ScanContext, rules: WalkRules) async {
        var measured: [(path: String, item: WalkedItem)] = []
        for path in data {
            if let item = await measure(path, rules: rules) { measured.append((path, item)) }
        }
        // One location that is in use, or could not be read, means the ID may still be in use.
        let isUnused = measured.count == data.count
            && measured.allSatisfy { $0.item.complete && $0.item.latestActivity < context.cutoff.nanoseconds }
        if !isUnused { measured = [] }

        var reasons: [String] = []
        if let orphan {
            guard let item = await measure(orphan.path, rules: rules) else { return }
            measured.append((orphan.path, item))
            let subject = orphan.associatedIDs.count == 1 ? "the ID" : "any of the IDs"
            let names = sanitized(orphan.associatedIDs.joined(separator: ", "))
            reasons.append("No installed app has \(subject) \(names), the only sign this job is unused")
        } else if !measured.isEmpty {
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
            risk: orphan == nil && measured.allSatisfy { isInside($0.path, context.home) } ? .review : .caution,
            reason: reasons.joined(separator: ". "), detector: id,
            needsAdmin: measured.contains { context.needsAdmin($0.path) }))
    }
}
