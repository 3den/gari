import Darwin
import os

// Metadata only: the walk never follows a link, never crosses a mount point, never opens a
// cloud placeholder (which would download it), and never reads file contents.

/// One directory entry. `name` is valid only inside the callback that receives it.
struct DirectoryEntry {
    enum Kind { case file, directory, symlink, other }

    var name: UnsafePointer<CChar>
    var kind = Kind.other
    var flags: UInt32 = 0
    var allocated: Int64 = 0
    /// Nanoseconds since 1970.
    var modified: Int64 = 0
    var accessed: Int64 = 0
    var links: UInt32 = 1
    var inode: UInt64 = 0
    var isMountPoint = false
    var error: Int32 = 0

    var isPlaceholder: Bool { flags & UInt32(SF_DATALESS) != 0 }
}

// From <sys/attr.h>. Spelled out because Swift imports the macros with mixed integer types.
private let commonReturned: UInt32 = 0x8000_0000
private let commonError: UInt32 = 0x2000_0000
private let commonName: UInt32 = 0x0000_0001
private let commonObjectType: UInt32 = 0x0000_0008
private let commonModified: UInt32 = 0x0000_0400
private let commonAccessed: UInt32 = 0x0000_1000
private let commonFlags: UInt32 = 0x0004_0000
private let commonFileID: UInt32 = 0x0200_0000
private let directoryMountStatus: UInt32 = 0x0000_0004
private let fileLinkCount: UInt32 = 0x0000_0001
private let fileAllocated: UInt32 = 0x0000_0004

/// Reads every entry of an open directory with `getattrlistbulk`: one system call per batch, not per file.
/// Returns 0, or the `errno` that ended the read.
func readEntries(_ descriptor: Int32, _ body: (DirectoryEntry) -> Void) -> Int32 {
    var request = attrlist()
    request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
    request.commonattr = commonReturned | commonError | commonName | commonObjectType
        | commonModified | commonAccessed | commonFlags | commonFileID
    request.dirattr = directoryMountStatus
    request.fileattr = fileLinkCount | fileAllocated

    return withUnsafeTemporaryAllocation(byteCount: 64 * 1024, alignment: 8) { buffer in
        while true {
            let count = getattrlistbulk(descriptor, &request, buffer.baseAddress!, buffer.count, 0)
            if count < 0 {
                if errno == EINTR { continue }
                return errno
            }
            if count == 0 { return 0 }
            var start = UnsafeRawPointer(buffer.baseAddress!)
            for _ in 0..<count {
                body(parse(start))
                start += Int(start.load(as: UInt32.self))
            }
        }
    }
}

/// Attributes are packed in the order of their bits, 4-byte aligned, after the length and the returned set.
private func parse(_ start: UnsafeRawPointer) -> DirectoryEntry {
    var field = start + MemoryLayout<UInt32>.size
    func take<T>(_ type: T.Type) -> T {
        defer { field += MemoryLayout<T>.size }
        return field.loadUnaligned(as: type)
    }
    func nanoseconds(_ time: timespec) -> Int64 { Int64(time.tv_sec) * 1_000_000_000 + Int64(time.tv_nsec) }

    let returned = take(attribute_set_t.self)
    let error = returned.commonattr & commonError != 0 ? take(UInt32.self) : 0
    let nameField = field
    let name = take(attrreference_t.self)
    var entry = DirectoryEntry(name: (nameField + Int(name.attr_dataoffset)).assumingMemoryBound(to: CChar.self))
    entry.error = Int32(bitPattern: error)
    if returned.commonattr & commonObjectType != 0 {
        switch take(UInt32.self) {
        case VREG.rawValue: entry.kind = .file
        case VDIR.rawValue: entry.kind = .directory
        case VLNK.rawValue: entry.kind = .symlink
        default: entry.kind = .other
        }
    }
    if returned.commonattr & commonModified != 0 { entry.modified = nanoseconds(take(timespec.self)) }
    if returned.commonattr & commonAccessed != 0 { entry.accessed = nanoseconds(take(timespec.self)) }
    if returned.commonattr & commonFlags != 0 { entry.flags = take(UInt32.self) }
    if returned.commonattr & commonFileID != 0 { entry.inode = take(UInt64.self) }
    if returned.dirattr & directoryMountStatus != 0 {
        entry.isMountPoint = take(UInt32.self) & UInt32(DIR_MNTSTATUS_MNTPOINT) != 0
    }
    if returned.fileattr & fileLinkCount != 0 { entry.links = take(UInt32.self) }
    if returned.fileattr & fileAllocated != 0 { entry.allocated = take(Int64.self) }
    return entry
}

/// What a walk learned about a folder and everything inside it.
struct Subtree: Sendable {
    /// Allocated bytes. A hard-linked file counts once per scan.
    var size: Int64 = 0
    /// Latest access or modification of anything inside, in nanoseconds since 1970.
    var latestActivity: Int64 = 0
    var latestModification: Int64 = 0
    /// False when anything inside was skipped, unreadable, or already reported on its own.
    var complete = true
}

/// A subfolder after its own walk finished.
struct WalkedFolder: Sendable {
    var path: String
    var inode: UInt64
    /// The folder's own modification time, which records entries added and removed.
    var modified: Int64
    var isPackage: Bool
    var tree: Subtree
}

/// A folder's direct contents, handed to `WalkRules.finish` once every subfolder is done.
struct WalkedDirectory: Sendable {
    var path: String
    var folders: [WalkedFolder]
    /// Bytes of the files directly inside whose activity is before the cutoff.
    var oldFileBytes: Int64
}

/// Files that share an inode count once. One set serves a whole scan, so detectors never double count.
final class HardLinks: Sendable {
    private let seen = OSAllocatedUnfairLock(initialState: Set<UInt64>())

    func isFirstSighting(_ inode: UInt64) -> Bool {
        seen.withLock { $0.insert(inode).inserted }
    }
}

struct WalkRules: Sendable {
    /// Entries the walk leaves alone: never-entered locations and what another detector owns.
    var skip: @Sendable (_ path: String, _ flags: UInt32) -> Bool = { _, _ in false }
    var note: @Sendable (_ path: String, _ reason: String) -> Void = { _, _ in }
    /// Called after each folder is read, with the number of entries it held.
    var examined: @Sendable (_ count: Int, _ path: String) -> Void = { _, _ in }
    /// Called for each folder outside a package once its subfolders are done. It may clear `complete`.
    var finish: (@Sendable (_ tree: inout Subtree, _ directory: WalkedDirectory) -> Void)?
    /// Activity before this, in nanoseconds since 1970, makes a file old.
    var cutoff = Int64.min
    var links = HardLinks()
    var parallel = true
}

/// Folders the Finder shows as one item.
let packageExtensions: Set<String> = [
    "app", "bundle", "framework", "plugin", "kext", "appex", "xpc", "prefpane", "qlgenerator", "mdimporter",
    "saver", "component", "photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle",
    "logicx", "band", "xcodeproj", "xcworkspace", "xcarchive", "dsym", "docset", "playground", "rtfd",
    "sparsebundle", "vmwarevm", "pvm", "utm", "pkg", "mpkg", "download",
]

func isPackage(name: String) -> Bool {
    guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
    return packageExtensions.contains(name[name.index(after: dot)...].lowercased())
}

/// Walks the folder at `path` and returns its totals. Subfolders are walked concurrently when `rules.parallel` is set.
/// `modified` is the folder's own modification time, which counts as activity inside it.
/// Each call blocks only for short metadata reads, so the concurrency pool's width bounds the workers.
@concurrent
func walk(_ path: String, modified: Int64, insidePackage: Bool = false, rules: WalkRules) async -> Subtree {
    var tree = Subtree(latestActivity: modified, latestModification: modified)
    guard !Task.isCancelled else {
        tree.complete = false
        return tree
    }
    let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard descriptor >= 0 else {
        if errno != ENOENT { rules.note(path, String(cString: strerror(errno))) }
        tree.complete = false
        return tree
    }

    var folders: [WalkedFolder] = []
    var oldFileBytes: Int64 = 0
    var count = 0
    let prefix = path == "/" ? "/" : path + "/"
    let failure = readEntries(descriptor) { entry in
        count += 1
        if entry.error != 0 {
            rules.note(prefix + String(cString: entry.name), String(cString: strerror(entry.error)))
            tree.complete = false
            return
        }
        switch entry.kind {
        case .directory:
            let name = String(cString: entry.name)
            if entry.isMountPoint || entry.isPlaceholder || rules.skip(prefix + name, entry.flags) {
                tree.complete = false
                return
            }
            folders.append(WalkedFolder(
                path: prefix + name, inode: entry.inode, modified: entry.modified,
                isPackage: isPackage(name: name), tree: Subtree()))
        case .file:
            if entry.isPlaceholder || ProtectedLocations.isRestricted(entry.flags) {
                tree.complete = false
                return
            }
            let bytes = entry.links > 1 && !rules.links.isFirstSighting(entry.inode) ? 0 : entry.allocated
            let activity = max(entry.modified, entry.accessed)
            tree.size += bytes
            tree.latestActivity = max(tree.latestActivity, activity)
            tree.latestModification = max(tree.latestModification, entry.modified)
            if activity < rules.cutoff { oldFileBytes += bytes }
        case .symlink, .other:
            tree.size += entry.allocated
            tree.latestActivity = max(tree.latestActivity, entry.modified)
            tree.latestModification = max(tree.latestModification, entry.modified)
        }
    }
    close(descriptor)
    if failure != 0 {
        rules.note(path, String(cString: strerror(failure)))
        tree.complete = false
    }
    rules.examined(count, path)

    if rules.parallel && folders.count > 1 {
        await withTaskGroup(of: (Int, Subtree).self) { group in
            for (index, folder) in folders.enumerated() {
                group.addTask {
                    (index, await walk(folder.path, modified: folder.modified,
                                       insidePackage: insidePackage || folder.isPackage, rules: rules))
                }
            }
            for await (index, subtree) in group { folders[index].tree = subtree }
        }
    } else {
        for index in folders.indices {
            let folder = folders[index]
            folders[index].tree = await walk(
                folder.path, modified: folder.modified, insidePackage: insidePackage || folder.isPackage, rules: rules)
        }
    }

    for folder in folders {
        let subtree = folder.tree
        tree.size += subtree.size
        tree.latestActivity = max(tree.latestActivity, subtree.latestActivity)
        tree.latestModification = max(tree.latestModification, subtree.latestModification)
        tree.complete = tree.complete && subtree.complete
    }
    if !insidePackage, let finish = rules.finish {
        finish(&tree, WalkedDirectory(path: path, folders: folders, oldFileBytes: oldFileBytes))
    }
    return tree
}

/// The identity and totals of one item, read without following a link. Nil when it is missing, a link, or a placeholder.
struct WalkedItem: Sendable {
    var fingerprint: Fingerprint
    var latestActivity: Int64
    var complete: Bool
}

func measure(_ path: String, rules: WalkRules) async -> WalkedItem? {
    var info = stat()
    guard lstat(path, &info) == 0 else {
        if errno != ENOENT { rules.note(path, String(cString: strerror(errno))) }
        return nil
    }
    let kind = info.st_mode & S_IFMT
    guard kind == S_IFDIR || kind == S_IFREG, info.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
    let modified = Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec)
    var tree = Subtree()
    if kind == S_IFDIR {
        tree = await walk(path, modified: modified, rules: rules)
    } else {
        let accessed = Int64(info.st_atimespec.tv_sec) * 1_000_000_000 + Int64(info.st_atimespec.tv_nsec)
        tree.size = info.st_nlink > 1 && !rules.links.isFirstSighting(info.st_ino) ? 0 : Int64(info.st_blocks) * 512
        tree.latestActivity = max(modified, accessed)
        tree.latestModification = modified
    }
    return WalkedItem(
        fingerprint: Fingerprint(device: info.st_dev, inode: info.st_ino, size: tree.size, modified: tree.latestModification),
        latestActivity: tree.latestActivity, complete: tree.complete)
}

/// The files directly inside `path` whose activity is before `cutoff`, read again only when they form a finding.
func oldFiles(in path: String, cutoff: Int64, device: Int32) -> [(name: String, activity: Int64, fingerprint: Fingerprint)] {
    let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard descriptor >= 0 else { return [] }
    defer { close(descriptor) }
    var files: [(name: String, activity: Int64, fingerprint: Fingerprint)] = []
    _ = readEntries(descriptor) { entry in
        let activity = max(entry.modified, entry.accessed)
        guard entry.kind == .file, entry.error == 0, !entry.isPlaceholder, !ProtectedLocations.isRestricted(entry.flags),
              activity < cutoff else { return }
        files.append((String(cString: entry.name), activity,
                      Fingerprint(device: device, inode: entry.inode, size: entry.allocated, modified: entry.modified)))
    }
    return files
}
