import Foundation

/// Why an item stayed where it was.
public enum SkipReason: Error, Sendable, Hashable {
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
    /// With a helper, in admin mode, the items of a finding that needs administrator rights move through it.
    public func move(_ findings: [Finding], helper: (any AdminHelper)? = nil,
                     progress: @MainActor @Sendable (MoveResult) -> Void = { _ in }) async -> [MoveResult] {
        // In path order, so that a folder comes before anything inside it. What goes with an app comes after everything
        // else, because it moves only once its app has.
        let work = findings.flatMap { finding in
            finding.items.map { item in (finding: finding, item: item, isLate: finding.app.map { $0 != item } ?? false) }
        }.sorted { ($0.isLate ? 1 : 0, $0.item.path) < ($1.isLate ? 1 : 0, $1.item.path) }
        let references = launchReferences(home: home, helper: helper)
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
                    // In admin mode the helper's snapshot also sees the processes of root and other accounts.
                    let files = if let helper { helper.openFiles() } else { await openFiles() }
                    open = (files, .now)
                }
                let inUse = open?.files.map { files in
                    InUse(open: files, references: references.filter { !moved.contains($0.launchItem) })
                }
                // A task of its own, so that cancelling the batch does not cut this item's checks short: a cancelled
                // `walk` returns an incomplete tree.
                let administrator = finding.needsAdmin ? helper : nil
                outcome = await Task { await move(item, of: finding, inUse: inUse, helper: administrator) }.value
                if outcome == .moved { moved.append(item.path) }
            }
            let result = MoveResult(finding: finding.id, item: item, outcome: outcome)
            results.append(result)
            await progress(result)
        }
        return results
    }

    /// The verification sequence for one item. Every step that fails leaves the item where it is. With a helper, the item
    /// is read as administrator where the owner's account cannot read it, and it moves through the helper.
    private func move(_ item: FindingItem, of finding: Finding, inUse: InUse?, helper: (any AdminHelper)?) async -> MoveOutcome {
        let path = item.path
        // 1. Never a protected location, and nothing that is reached through a link.
        if isProtected(path, asAdministrator: helper != nil) { return .skipped(.protected) }
        do { _ = try state(path, helper: helper) } catch { return .skipped(error) }

        // 2. Still what the scan saw. The walk skips what every detector skips, so an unchanged item measures the same.
        var rules = WalkRules(helper: helper)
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
        guard let info = try? state(path, helper: helper), info.st_dev == item.fingerprint.device,
              info.st_ino == item.fingerprint.inode else { return .skipped(.changed) }
        if let helper {
            // The helper checks the device and inode once more as it renames the item into the owner's Trash.
            switch helper.send(.move(path: path, device: info.st_dev, inode: info.st_ino)) {
            case .moved: return .moved
            case .failed(let error) where error == ESTALE || error == ENOENT: return .skipped(.changed)
            case .failed(let error) where error == ELOOP: return .skipped(.symbolicLink)
            case .failed(let error): return .skipped(.failed(String(cString: strerror(error))))
            default: return .skipped(.failed("HD Janitor's helper did not answer"))
            }
        }
        do {
            try await trash.move(item.url)
        } catch {
            return .skipped(Self.reason(for: error))
        }
        return .moved
    }

    /// The item's state without following a link, read through the helper when the owner's account may not look.
    private func state(_ path: String, helper: (any AdminHelper)?) throws(SkipReason) -> stat {
        var info = stat()
        if fstatat(AT_FDCWD, path, &info, AT_SYMLINK_NOFOLLOW_ANY) != 0 {
            let error = errno
            guard isDenied(error), let listing = helper?.walk(path, device: nil, deep: false) else {
                throw error == ELOOP ? .symbolicLink : .changed
            }
            guard let item = listing.item else { throw listing.error == ELOOP ? .symbolicLink : .changed }
            info = item.info
        }
        if info.st_mode & S_IFMT == S_IFLNK { throw .symbolicLink }
        return info
    }

    /// The never-entered, never-reported-whole, and never-listed tables, plus `~/Library`, what holds the home folder, and
    /// this app. As administrator, the cache and log locations of another user's home are let through.
    func isProtected(_ path: String, asAdministrator: Bool = false) -> Bool {
        protected.covers(path) && !(asAdministrator && protected.isInOtherUsersCache(path, orItsFolder: false))
            || protected.isNeverWhole(path) || ProtectedLocations.isNeverListed(path) || path == home + "/Library"
            || isInside(home, path) || app.map { isInside($0, path) || isInside(path, $0) } == true
    }

    /// Missing permission is a reason of its own, because a move as the owner never asks for administrator rights.
    static func reason(for error: any Error) -> SkipReason {
        let errors = sequence(first: error as NSError) { $0.userInfo[NSUnderlyingErrorKey] as? NSError }
        let isDenied = errors.contains { error in
            error.domain == NSCocoaErrorDomain && error.code == NSFileWriteNoPermissionError
                || error.domain == NSPOSIXErrorDomain && [EACCES, EPERM].contains(Int32(error.code))
        }
        return isDenied ? .noPermission : .failed(error.localizedDescription)
    }
}
