import Foundation

/// Whether Time Machine backs a folder up.
public enum BackupStatus: Sendable, Hashable {
    case included
    case excluded
    /// Excluded by its path, with nothing there now.
    case missing
    /// The check failed.
    case unknown
}

/// Raw values are the `tmutil` verbs.
public enum ExclusionChange: String, Sendable {
    case exclude = "addexclusion"
    case include = "removeexclusion"
}

/// Why the list of exclusions cannot be shown.
public enum ExclusionListError: Error, Hashable {
    case runningAsRoot
    /// macOS lets only an app with Full Disk Access read the list.
    case noAccess
    case unreadable
}

/// What a change did, judged by the statuses and the list afterwards and not by what `tmutil` returned.
public struct ExclusionOutcome: Sendable, Hashable {
    public var changed: [String] = []
    public var failures: [ScanNote] = []
    /// Folders taken off the list that are still not backed up.
    public var stillExcluded: [ScanNote] = []
    /// The password was turned down, so nothing ran.
    public var isWrongPassword = false
    public var needsFullDiskAccess = false
}

public enum FolderSizeEvent: Sendable {
    /// Allocated bytes, or nil for what is not measured.
    case size(path: String, bytes: Int64?)
    case note(ScanNote)
}

/// Time Machine's fixed-path exclusions: what is excluded, what could be, and changing it.
public struct TimeMachine: Sendable {
    let home: String
    let settings: String
    let folders: [String]
    let locations: [CacheLocation]
    let protected: ProtectedLocations
    let device: Int32?
    let runner: any TmutilRunner
    /// How long to wait between looks at a settings file that macOS has not written yet.
    let settle: Duration

    /// The defaults are the current user's home and the real settings. Tests pass fixtures.
    public init(home: URL = .homeDirectory, settings: String = "/Library/Preferences/com.apple.TimeMachine.plist",
                folders: [String] = backupFolders, locations: [CacheLocation] = CacheLocation.standard(),
                protected: ProtectedLocations? = nil, device: Int32? = nil,
                runner: any TmutilRunner = SystemTmutil(), settle: Duration = .milliseconds(200)) {
        self.home = realPath(home.path(percentEncoded: false))
        self.settings = settings
        self.folders = folders
        self.locations = locations
        self.protected = protected ?? .standard(home: self.home)
        self.device = device ?? DiskScanner.device(of: "/")
        self.runner = runner
        self.settle = settle
    }

    /// The fixed-path exclusions, as Time Machine's settings file lists them.
    public func excluded() throws(ExclusionListError) -> [String] {
        if geteuid() == 0 { throw .runningAsRoot }
        guard readFile(settings, { _, _ in true }) != nil else {
            switch errno {
            case ENOENT: return []
            case EPERM, EACCES: throw .noAccess
            default: throw .unreadable
            }
        }
        guard let content = readPropertyList(settings, limit: 4 << 20) else { throw .unreadable }
        guard let entries = content["SkipPaths"] else { return [] }
        guard let paths = entries as? [String] else { throw .unreadable }
        var seen: Set<String> = []
        return paths.map { path in
            let path = path.hasPrefix("~") ? (path as NSString).expandingTildeInPath : path
            return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        }.filter { seen.insert($0).inserted }
    }

    /// The known folders that are still backed up, or whose check failed. Never one that is excluded or inside an excluded one.
    public func suggestions(excluded: [String]) async -> [String: BackupStatus] {
        let rules = WalkRules(device: device)
        // macOS leaves the per-user cache folder out by itself.
        let ownCache = CacheLocation.darwinUserCacheFolder()
        let known = folders.resolved(home: home) + locations.map { $0.resolved(home: home) }.filter { $0 != ownCache }
        let existing = known.filter { path in rules.start(path).map { $0.info.st_mode & S_IFMT == S_IFDIR } ?? false }
        let candidates = outermost(existing).filter { path in !excluded.contains { isInside(path, $0) } }
        return await statuses(of: candidates).filter { $0.value != .excluded }
    }

    /// What `tmutil` says about each path. Anything but a clear answer is `unknown`.
    func statuses(of paths: [String]) async -> [String: BackupStatus] {
        let askable = paths.filter(isPlainPath)
        var found: [String: BackupStatus] = [:]
        let batch = 100
        for start in stride(from: 0, to: askable.count, by: batch) {
            let result = await runner.run(["isexcluded"] + askable[start..<min(start + batch, askable.count)], password: nil)
            guard result.status == 0 else { continue }
            for line in result.output.split(separator: "\n") {
                guard let slash = line.firstIndex(of: "/") else { continue }
                let path = String(line[slash...])
                if line.hasPrefix("[Excluded]") {
                    found[path] = .excluded
                } else if line.hasPrefix("[Included]") {
                    found[path] = .included
                }
            }
        }
        return Dictionary(paths.map { ($0, found[$0] ?? .unknown) }, uniquingKeysWith: { first, _ in first })
    }

    /// Whether anything is at an excluded path. One that cannot be looked at counts as there.
    public func status(ofExcluded path: String) -> BackupStatus {
        var info = stat()
        return lstat(path, &info) != 0 && (errno == ENOENT || errno == ENOTDIR) ? .missing : .excluded
    }

    /// The top-level folder that a deep path is grouped under: one more than two folders below the home folder or `/`.
    public func topFolder(of path: String) -> String? {
        let base = isInside(path, home) ? home : ""
        let names = path.dropFirst(base.count).split(separator: "/")
        return names.count > 2 ? base + "/" + names[0] : nil
    }

    /// Measures each path, leaving out the excluded folders inside it, so that sizes add up.
    /// Ending the stream's consumer cancels the work.
    public func sizes(of paths: [String], excluded: [String]) -> AsyncStream<FolderSizeEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: FolderSizeEvent.self)
        let excluded = Set(excluded)
        let task = Task { [protected, device] in
            await withDiscardingTaskGroup { group in
                for path in paths {
                    group.addTask {
                        var rules = WalkRules(device: device)
                        rules.note = { continuation.yield(.note(ScanNote(location: URL(filePath: $0), reason: $1))) }
                        rules.skip = { candidate, flags in
                            (candidate != path && excluded.contains(candidate)) || protected.isNeverEntered(candidate, flags: flags)
                        }
                        let item = protected.covers(path) ? nil : await measure(path, rules: rules)
                        if !Task.isCancelled { continuation.yield(.size(path: path, bytes: item?.size)) }
                    }
                }
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    /// Changes the whole batch with one password, then reads the statuses and the list again.
    public func apply(_ change: ExclusionChange, to paths: [String], password: String) async -> ExclusionOutcome {
        var outcome = ExclusionOutcome()
        func fail(_ path: String, _ reason: String) {
            outcome.failures.append(ScanNote(location: URL(filePath: path), reason: reason))
        }
        let accepted = paths.filter(isPlainPath)
        for path in paths where !isPlainPath(path) { fail(path, "The name holds control characters, so it is not passed on") }
        guard !accepted.isEmpty else { return outcome }

        // shortcut: one command line holds about 1 MB of paths, split it when a selection outgrows that.
        let result = await runner.run([change.rawValue, "-p"] + accepted, password: password)
        if result.isWrongPassword { return ExclusionOutcome(isWrongPassword: true) }
        outcome.needsFullDiskAccess = result.status != 0 && result.output.contains("Full Disk Access")
        let listed = await list(after: change, to: accepted, waiting: result.status == 0)
        let statuses = await statuses(of: accepted)
        for path in accepted {
            let status = statuses[path] ?? .unknown
            switch change {
            case .exclude where status == .excluded:
                outcome.changed.append(path)
            case .include where status == .included || listed?.contains(path) == false:
                outcome.changed.append(path)
                if status == .excluded {
                    outcome.stillExcluded.append(ScanNote(
                        location: URL(filePath: path), reason: "macOS leaves it out, or it lies inside another excluded folder"))
                }
            default:
                fail(path, failure(change, status: status, result: result))
            }
        }
        return outcome
    }

    private func failure(_ change: ExclusionChange, status: BackupStatus, result: CommandResult) -> String {
        // sudo can add notices of its own, so tmutil's line goes first.
        let lines = result.output.split(separator: "\n")
        let message = sanitized(String(lines.first { $0.hasPrefix("tmutil:") } ?? lines.first ?? ""))
        if result.status != 0, !message.isEmpty { return message }
        if status == .unknown { return "Its status could not be checked" }
        return change == .exclude ? "Time Machine still backs it up" : "Time Machine still excludes it"
    }

    /// The list once it shows the change, which macOS may write a moment later. Nil when it cannot be read.
    private func list(after change: ExclusionChange, to paths: [String], waiting: Bool) async -> Set<String>? {
        for attempt in 0..<10 {
            if attempt > 0 { try? await Task.sleep(for: settle) }
            guard let listed = try? Set(excluded()) else { return nil }
            let isWritten = change == .exclude ? listed.isSuperset(of: paths) : listed.isDisjoint(with: paths)
            if isWritten || !waiting || attempt == 9 { return listed }
        }
        return nil
    }
}
