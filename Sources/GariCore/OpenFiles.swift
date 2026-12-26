import Darwin
import Foundation

/// What other processes have open or are running at one moment.
public struct OpenFiles: Sendable, Codable {
    struct FileID: Hashable, Sendable, Codable {
        var device: Int32
        var inode: UInt64
    }

    /// Open files, working folders, and running programs, as `normalized` paths. Sorted, so that one search finds
    /// what lies inside a folder.
    private(set) var paths: [String]
    private(set) var files: Set<FileID>

    init(paths: [String] = [], files: Set<FileID> = []) {
        self.paths = Set(paths.map(normalized)).sorted()
        self.files = files
    }

    /// Asks `lsof` and the process table about every process but the app's. Nil when the answer is not complete, which
    /// leaves nothing verified.
    public static func snapshot() async -> OpenFiles? {
        await snapshot(excluding: getpid())
    }

    /// As root, `lsof` shows every process. The helper leaves out the app's.
    static func snapshot(excluding app: Int32) async -> OpenFiles? {
        let lsof = await runProcess(URL(filePath: "/usr/sbin/lsof"), ["-nP", "-F0pcfDin"], limit: 45)
        guard var open = OpenFiles(lsof: lsof, ownProcess: app) else { return nil }
        // Run by the owner, `lsof` shows only the owner's processes. The program of every other one is known too.
        open.paths = Set(open.paths + programs(excluding: app).map(normalized)).sorted()
        return open
    }

    /// Reads what `lsof -F0pcfDin` printed: fields that end in a zero byte, each named by its first letter.
    init?(lsof: CommandResult, ownProcess: Int32 = getpid()) {
        guard lsof.status == 0, lsof.errors.isEmpty, lsof.output.hasPrefix("p") else { return nil }
        var paths: Set<String> = []
        var files: Set<FileID> = []
        var commands = 0
        var isOwn = false
        // A file's inode counts only with the device of the same file.
        var device: Int32?
        for field in lsof.output.utf8.split(separator: 0) {
            // Every line of fields ends in a line break.
            let field = field.drop { $0 == UInt8(ascii: "\n") }
            guard let key = field.first else { continue }
            let value = String(decoding: field.dropFirst(), as: UTF8.self)
            switch key {
            case UInt8(ascii: "p"):
                isOwn = value == String(ownProcess)
                device = nil
            case _ where isOwn:
                continue
            case UInt8(ascii: "c"):
                commands += 1
            case UInt8(ascii: "f"):
                device = nil
            case UInt8(ascii: "D"):
                device = UInt32(value.dropFirst(2), radix: 16).map(Int32.init(bitPattern:))
            case UInt8(ascii: "i"):
                if let device, let inode = UInt64(value) { files.insert(FileID(device: device, inode: inode)) }
            case UInt8(ascii: "n"):
                if value.hasPrefix("/") { paths.insert(normalized(value)) }
            default:
                break
            }
        }
        guard !paths.isEmpty, !files.isEmpty, commands > 0 else { return nil }
        self.paths = paths.sorted()
        self.files = files
    }

    /// True when another process has the item, or anything inside it, open, or runs a program from inside it.
    func uses(_ item: FindingItem) -> Bool {
        if files.contains(FileID(device: item.fingerprint.device, inode: item.fingerprint.inode)) { return true }
        let path = normalized(item.path)
        func firstFrom(_ start: String) -> String? {
            var (low, high) = (0, paths.count)
            while low < high {
                let middle = (low + high) / 2
                if paths[middle] < start { low = middle + 1 } else { high = middle }
            }
            return low < paths.count ? paths[low] : nil
        }
        let inside = path == "/" ? "/" : path + "/"
        return firstFrom(path) == path || firstFrom(inside)?.hasPrefix(inside) == true
    }

    /// The program of every process but the app's.
    private static func programs(excluding app: Int32) -> [String] {
        var processes = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&processes, Int32(processes.count * MemoryLayout<pid_t>.size))
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return processes.prefix(Int(max(count, 0))).filter { $0 != app }.compactMap { process in
            let length = proc_pidpath(process, &buffer, UInt32(buffer.count))
            return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
        }
    }
}

/// The form in which paths are compared with what is open: the volume ignores case and how an accent is composed.
func normalized(_ path: String) -> String {
    path.decomposedStringWithCanonicalMapping.lowercased()
}

/// A path that a launch agent or daemon names as its program or as an argument.
struct LaunchReference: Sendable, Hashable {
    var launchItem: String
    /// As `normalized` gives it.
    var path: String
}

/// What the launch items of this Mac name, each also with its links resolved.
func launchReferences(home: String, helper: (any AdminHelper)? = nil) -> [LaunchReference] {
    LaunchItem.all(in: launchItemFolders.resolved(home: home), rules: WalkRules(helper: helper)).flatMap { item in
        item.namedPaths.map { LaunchReference(launchItem: item.path, path: $0) }
    }
}

/// What is in use, so that it is neither listed as junk nor moved.
struct InUse: Sendable {
    var open: OpenFiles
    var references: [LaunchReference]

    /// Why the item must stay, or nil. A launch item that belongs to the same finding does not hold the finding back.
    func reason(for item: FindingItem, of finding: Finding) -> SkipReason? {
        if open.uses(item) { return .inUse }
        let path = normalized(item.path)
        let isNamed = references.contains { reference in
            isInside(reference.path, path) && !finding.items.contains { $0.path == reference.launchItem }
        }
        return isNamed ? .launchItem : nil
    }
}
