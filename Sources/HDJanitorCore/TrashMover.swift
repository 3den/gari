import Foundation

/// Why an item stayed where it was.
public enum SkipReason: Sendable, Hashable {
    /// A location that is never moved: the disk, the home folder, `~/Library`, a personal folder, or this app.
    case protected
    /// The item is a symbolic link, or lies behind one.
    case symbolicLink
    /// It is gone, or no longer what the scan saw.
    case changed
    /// Something inside could not be read, so it could not be compared with the scan.
    case unreadable
    /// Another process has it open, or runs a program from inside it.
    case inUse
    /// A launch agent or daemon names it.
    case launchItem
    /// The list of open files could not be read.
    case unverified
    /// No kept copy with the same content is left.
    case keptCopyChanged
    case noPermission
    /// Its app stayed, so what goes with the app stays too.
    case appStayed
    /// The Trash turned it down, with the system's reason.
    case failed(String)
    /// The owner stopped the batch before this item.
    case cancelled
    case runningAsRoot
}

public enum MoveOutcome: Sendable, Hashable {
    case moved
    /// It went to the Trash inside this item, which was moved in the same batch.
    case movedWith(URL)
    case skipped(SkipReason)
}

public struct MoveResult: Sendable, Hashable {
    public var finding: Finding.ID
    public var item: FindingItem
    public var outcome: MoveOutcome

    public init(finding: Finding.ID, item: FindingItem, outcome: MoveOutcome) {
        self.finding = finding
        self.item = item
        self.outcome = outcome
    }
}

extension [MoveResult] {
    /// What went to the Trash itself, not inside something else.
    public var moved: [FindingItem] {
        filter { $0.outcome == .moved }.map(\.item)
    }

    /// The bytes that went to the Trash. A file with several names counts once.
    public var movedSize: Int64 {
        Dictionary(moved.map { ([$0.fingerprint.device.description, $0.fingerprint.inode.description], $0.fingerprint.size) },
                   uniquingKeysWith: { first, _ in first }).values.reduce(0, +)
    }
}

/// Moves findings to the Trash, one item at a time, each verified immediately before it moves.
public struct TrashMover: Sendable {
    let trash: any Trash
    let home: String
    let app: String?
    let protected: ProtectedLocations
    let openFiles: @Sendable () async -> OpenFiles?

    /// The defaults are the system Trash, the current user's home, and this app. Tests pass fixtures.
    public init(trash: any Trash = SystemTrash(), home: URL = .homeDirectory, app: URL? = Bundle.main.bundleURL,
                protected: ProtectedLocations? = nil, openFiles: @escaping @Sendable () async -> OpenFiles? = OpenFiles.snapshot) {
        self.trash = trash
        // Item paths have their links resolved, so these must too.
        self.home = realPath(home.path(percentEncoded: false))
        self.app = app.map { realPath($0.path(percentEncoded: false)) }
        self.protected = protected ?? .standard(home: self.home)
        self.openFiles = openFiles
    }

    /// Moves every item it can and says what happened to each. One failure does not stop the batch, and nothing is
    /// ever deleted. Cancelling the task stops after the current item.
    public func move(_ findings: [Finding], progress: @MainActor @Sendable (MoveResult) -> Void = { _ in }) async -> [MoveResult] {
        // In path order, so that a folder comes before anything inside it. What goes with an app comes after everything
        // else, because it moves only once its app has.
        let work = findings.flatMap { finding in
            finding.items.map { item in (finding: finding, item: item, isLate: finding.app.map { $0 != item } ?? false) }
        }.sorted { ($0.isLate ? 1 : 0, $0.item.path) < ($1.isLate ? 1 : 0, $1.item.path) }
        let references = launchReferences(home: home)
        var open: (files: OpenFiles?, read: ContinuousClock.Instant)?
        var moved: [String] = []
        var results: [MoveResult] = []
        for (finding, item, isLate) in work {
            let outcome: MoveOutcome
            if geteuid() == 0 {
                outcome = .skipped(.runningAsRoot)
            } else if Task.isCancelled {
                outcome = .skipped(.cancelled)
            } else if let container = moved.first(where: { isInside(item.path, $0) }) {
                outcome = .movedWith(URL(filePath: container))
            } else if isLate, let app = finding.app, !moved.contains(where: { isInside(app.path, $0) }) {
                // The data of an app that stays is never touched.
                outcome = .skipped(.appStayed)
            } else {
                // What was open two seconds ago says little about now.
                if open.map({ ContinuousClock.now - $0.read > .seconds(2) }) ?? true {
                    open = (await openFiles(), .now)
                }
                let inUse = open?.files.map { files in
                    InUse(open: files, references: references.filter { !moved.contains($0.launchItem) })
                }
                // A task of its own, so that cancelling the batch does not cut this item's checks short: a cancelled
                // `walk` returns an incomplete tree.
                outcome = await Task { await move(item, of: finding, inUse: inUse) }.value
                if outcome == .moved { moved.append(item.path) }
            }
            let result = MoveResult(finding: finding.id, item: item, outcome: outcome)
            results.append(result)
            await progress(result)
        }
        return results
    }

    /// The verification sequence for one item. Every step that fails leaves the item where it is.
    private func move(_ item: FindingItem, of finding: Finding, inUse: InUse?) async -> MoveOutcome {
        let path = item.path
        // 1. Never a protected location, and nothing that is reached through a link.
        if isProtected(path) { return .skipped(.protected) }
        var info = stat()
        guard fstatat(AT_FDCWD, path, &info, AT_SYMLINK_NOFOLLOW_ANY) == 0 else {
            return .skipped(errno == ELOOP ? .symbolicLink : .changed)
        }
        if info.st_mode & S_IFMT == S_IFLNK { return .skipped(.symbolicLink) }

        // 2. Still what the scan saw. The walk skips what every detector skips, so an unchanged item measures the same.
        var rules = WalkRules()
        rules.skip = { _, flags in ProtectedLocations.isRestricted(flags) }
        guard let now = await measure(path, rules: rules), now.fingerprint == item.fingerprint else { return .skipped(.changed) }
        guard now.complete else { return .skipped(.unreadable) }

        // 3. Not in use.
        guard let inUse else { return .skipped(.unverified) }
        if let reason = inUse.reason(for: item, of: finding) { return .skipped(reason) }

        // 4. A duplicate goes only while a kept copy still has its content. Nothing else watches the kept copy.
        if finding.category == .duplicate,
           !finding.related.contains(where: { sameContent(path, $0.path(percentEncoded: false)) }) {
            return .skipped(.keptCopyChanged)
        }

        // 5. The checks took time, so the item must still be the same file when it moves.
        guard fstatat(AT_FDCWD, path, &info, AT_SYMLINK_NOFOLLOW_ANY) == 0, info.st_dev == item.fingerprint.device,
              info.st_ino == item.fingerprint.inode else { return .skipped(.changed) }
        do {
            try await trash.move(item.url)
        } catch {
            return .skipped(Self.reason(for: error))
        }
        return .moved
    }

    /// The never-entered and never-reported-whole tables, plus `~/Library`, what holds the home folder, and this app.
    func isProtected(_ path: String) -> Bool {
        protected.covers(path) || protected.isNeverWhole(path) || path == home + "/Library" || isInside(home, path)
            || app.map { isInside($0, path) || isInside(path, $0) } == true
    }

    /// Missing permission is a reason of its own, because moving never asks for administrator rights.
    static func reason(for error: any Error) -> SkipReason {
        let errors = sequence(first: error as NSError) { $0.userInfo[NSUnderlyingErrorKey] as? NSError }
        let isDenied = errors.contains { error in
            error.domain == NSCocoaErrorDomain && error.code == NSFileWriteNoPermissionError
                || error.domain == NSPOSIXErrorDomain && [EACCES, EPERM].contains(Int32(error.code))
        }
        return isDenied ? .noPermission : .failed(error.localizedDescription)
    }
}
