import Foundation
import os

public protocol Detector: Sendable {
    var id: String { get }
    var title: String { get }
    /// Reports findings and notes through `context`, and returns early when the task is cancelled.
    func scan(_ context: ScanContext) async
}

public struct ScanProgress: Sendable, Hashable {
    /// The `Detector.id` that is working.
    public var detector: String
    /// Files and folders examined so far.
    public var examined: Int
    /// A folder the detector read most recently.
    public var location: URL
}

public enum ScanEvent: Sendable {
    case started(detector: String)
    case finding(Finding)
    case note(ScanNote)
    case progress(ScanProgress)
    case finished(detector: String)
}

public enum ScanRefusal: Error, Hashable {
    case runningAsRoot
    case notAFolder(URL)
    case notOnStartupDisk(URL)
}

/// The items each detector of a scan has reported, so that another detector can leave them out.
final class ReportedItems: Sendable {
    private struct State {
        var items: [String: [FindingItem]] = [:]
        var running: Set<String>
        var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]
    }
    private let state: OSAllocatedUnfairLock<State>

    init(detectors: [String]) {
        state = OSAllocatedUnfairLock(initialState: State(running: Set(detectors)))
    }

    func add(_ items: [FindingItem], by detector: String) {
        state.withLock { $0.items[detector, default: []] += items }
    }

    /// Called when a detector's scan returns, which it also does when cancelled. Lets the waiting ones continue.
    func finish(_ detector: String) {
        let waiting = state.withLock { state in
            state.running.remove(detector)
            return state.waiting.removeValue(forKey: detector) ?? []
        }
        for continuation in waiting { continuation.resume() }
    }

    /// Waits until the detector is done. One that is not part of the scan has reported nothing.
    func items(of detector: String) async -> [FindingItem] {
        await withCheckedContinuation { continuation in
            let waits = state.withLock { state in
                guard state.running.contains(detector) else { return false }
                state.waiting[detector, default: []].append(continuation)
                return true
            }
            if !waits { continuation.resume() }
        }
        return state.withLock { $0.items[detector] ?? [] }
    }
}

/// What a detector needs for one scan: the options, the home folder, and where to send results.
public struct ScanContext: Sendable {
    public let options: ScanOptions
    /// The home folder's path with links resolved.
    public let home: String
    /// The system Applications folder.
    public let applications: String
    public let started: Date
    let detector: String
    let device: Int32
    let links: HardLinks
    /// Nil when what is in use could not be read.
    let inUse: InUse?
    /// Reads what the owner's account cannot, in admin mode. Nil in standard mode.
    let helper: (any AdminHelper)?
    private let reported: ReportedItems
    private let send: @Sendable (ScanEvent) -> Void
    private let notes: OSAllocatedUnfairLock<Set<ScanNote>>
    private let examined: OSAllocatedUnfairLock<Int>

    init(options: ScanOptions, home: String, applications: String, started: Date, detector: String, device: Int32,
         links: HardLinks, inUse: InUse?, helper: (any AdminHelper)?, reported: ReportedItems, notes: OSAllocatedUnfairLock<Set<ScanNote>>, send: @escaping @Sendable (ScanEvent) -> Void) {
        self.options = options
        self.home = home
        self.applications = applications
        self.started = started
        self.detector = detector
        self.device = device
        self.links = links
        self.inUse = inUse
        self.helper = helper
        self.reported = reported
        self.notes = notes
        self.send = send
        self.examined = OSAllocatedUnfairLock(initialState: 0)
    }

    /// Activity before this moment makes an item unused.
    public var cutoff: Date {
        started.addingTimeInterval(-Double(options.unusedAfterDays) * 86400)
    }

    /// Something in use is not junk, so it is left off the list, and no other detector lists it either.
    /// Possible malware is listed whether or not it is in use. Nothing inside a system-support folder is listed.
    public func report(_ finding: Finding) {
        reported.add(finding.items, by: detector)
        guard var finding = finding.without(ProtectedLocations.systemSupport.map { URL(filePath: $0) }) else { return }
        if let inUse, finding.category != .malware {
            let used = finding.items.filter { inUse.reason(for: $0, of: finding) != nil }
            // An uninstalled app's data is in use as a whole, and so is an unused app when the app itself or a launch
            // item of its own is. Otherwise only the items in use are left off.
            let isWhole = finding.category == .leftover || finding.app != nil
                && used.contains { $0 == finding.app || isLaunchItem($0.url, home: URL(filePath: home)) }
            guard used.isEmpty || !isWhole, let rest = finding.without(used.map(\.url)) else { return }
            finding = rest
        }
        send(.finding(finding))
    }

    /// Waits until the other detectors finish, and returns what they reported. Two detectors must never wait for each other.
    func items(reportedBy detectors: [String]) async -> [FindingItem] {
        var items: [FindingItem] = []
        for detector in detectors { items += await reported.items(of: detector) }
        return items
    }

    /// Records a location the scan could not read. A repeated note is sent once.
    public func note(_ path: String, _ reason: String) {
        let note = ScanNote(location: URL(filePath: path), reason: reason)
        if notes.withLock({ $0.insert(note).inserted }) { send(.note(note)) }
    }

    /// Adds to the examined count and sends progress about every 20,000 items.
    func examined(_ count: Int, at path: String) {
        let step = 20_000
        let total = examined.withLock { total -> Int? in
            let before = total
            total += count
            return before / step != total / step ? total : nil
        }
        if let total { send(.progress(ScanProgress(detector: detector, examined: total, location: URL(filePath: path)))) }
    }

    /// Walk rules wired to this scan: its notes, progress, shared hard-link set, disk, and helper.
    func walkRules() -> WalkRules {
        WalkRules(note: note, examined: examined(_:at:), links: links, device: device, helper: helper)
    }

    /// True when the owner cannot move the item without administrator rights: the owner cannot write its folder, the
    /// folder is sticky and the owner owns neither, or it is a folder the owner cannot write.
    public func needsAdmin(_ path: String) -> Bool {
        let folder = split(path).parent
        var item = stat()
        var parent = stat()
        guard access(folder, W_OK) == 0, lstat(path, &item) == 0, lstat(folder, &parent) == 0 else { return true }
        if parent.st_mode & S_ISVTX != 0 && parent.st_uid != getuid() && item.st_uid != getuid() { return true }
        return item.st_mode & S_IFMT == S_IFDIR && access(path, W_OK) != 0
    }
}

public struct DiskScanner: Sendable {
    public let detectors: [any Detector]
    let home: String
    let applications: String
    let startupDevice: Int32
    let openFiles: @Sendable () async -> OpenFiles?

    /// The defaults are the current user's home, `/Applications`, the device of `/`, and what is open now.
    /// Tests pass fixtures.
    public init(detectors: [any Detector] = [
        CacheDetector(), UnusedItemDetector(), UnusedAppDetector(), LeftoverDetector(), DuplicateDetector(), MalwareDetector(),
    ], home: URL = .homeDirectory,
                applications: URL = URL(filePath: "/Applications"), startupDevice: Int32? = nil,
                openFiles: @escaping @Sendable () async -> OpenFiles? = OpenFiles.snapshot) {
        self.detectors = detectors
        self.openFiles = openFiles
        self.applications = realPath(applications.path(percentEncoded: false))
        self.home = realPath(home.path(percentEncoded: false))
        self.startupDevice = startupDevice ?? Self.device(of: "/") ?? 0
    }

    static func device(of path: String) -> Int32? {
        var info = stat()
        return stat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR ? info.st_dev : nil
    }

    /// Checks that the scan may run: as a regular user, and only on the startup disk.
    public func validate(_ options: ScanOptions) throws(ScanRefusal) {
        if geteuid() == 0 { throw .runningAsRoot }
        if case .folders(let urls) = options.scope {
            for url in urls {
                guard let device = Self.device(of: url.path(percentEncoded: false)) else { throw .notAFolder(url) }
                if device != startupDevice { throw .notOnStartupDisk(url) }
            }
        }
    }

    /// Runs every detector concurrently and streams what they find. Ending the stream's consumer cancels the scan.
    /// With a helper, in admin mode, it also reads what the owner's account cannot.
    public func scan(_ options: ScanOptions, helper: (any AdminHelper)? = nil) throws(ScanRefusal) -> AsyncStream<ScanEvent> {
        try validate(options)
        let (stream, continuation) = AsyncStream.makeStream(of: ScanEvent.self)
        let started = Date.now
        let links = HardLinks()
        let reported = ReportedItems(detectors: detectors.map(\.id))
        let notes = OSAllocatedUnfairLock(initialState: Set<ScanNote>())
        let task = Task { [detectors, home, applications, startupDevice, openFiles] in
            // Read once, before anything is listed.
            // In admin mode the helper's snapshot also sees the processes of root and other accounts.
            let open = if let helper { helper.openFiles() } else { await openFiles() }
            let inUse = open.map { InUse(open: $0, references: launchReferences(home: home, helper: helper)) }
            if inUse == nil {
                continuation.yield(.note(ScanNote(location: URL(filePath: "/usr/sbin/lsof"),
                                                  reason: "Could not list the open files, so items in use are listed too")))
            }
            await withDiscardingTaskGroup { group in
                for detector in detectors {
                    group.addTask {
                        continuation.yield(.started(detector: detector.id))
                        await detector.scan(ScanContext(
                            options: options, home: home, applications: applications, started: started, detector: detector.id,
                            device: startupDevice, links: links, inUse: inUse, helper: helper, reported: reported, notes: notes, send: { continuation.yield($0) }))
                        reported.finish(detector.id)
                        continuation.yield(.finished(detector: detector.id))
                    }
                }
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }
}
