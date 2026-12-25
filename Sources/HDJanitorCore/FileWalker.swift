import Darwin
import os
import UniformTypeIdentifiers

// Metadata only: the walk never follows a link, never crosses a mount point, never opens a
// cloud placeholder (which would download it), and never reads file contents. `FileReader.swift` does that.

/// One directory entry. `name` is valid only inside the callback that receives it.
struct DirectoryEntry {
    enum Kind: UInt8, Codable { case file, directory, symlink, other }

    var name: UnsafePointer<CChar>
    var kind = Kind.other
    var flags: UInt32 = 0
    var allocated: Int64 = 0
    /// Bytes of content. It differs from `allocated` for a compressed or sparse file.
    var length: Int64 = 0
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
private let fileLength: UInt32 = 0x0000_0200

/// The owner's account may not read it, but the helper may.
func isDenied(_ error: Int32) -> Bool {
    error == EACCES || error == EPERM
}

/// Opens a folder to read its entries. A link anywhere in the path is refused, so a linked parent cannot lead the scan
/// to another disk. Returns a negative number, with `errno` set, when it fails.
func openFolder(_ path: String) -> Int32 {
    open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
}

/// Reads every entry of an open directory with `getattrlistbulk`: one system call per batch, not per file.
/// Returns 0, or the `errno` that ended the read.
func readEntries(_ descriptor: Int32, _ body: (DirectoryEntry) -> Void) -> Int32 {
    var request = attrlist()
    request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
    request.commonattr = commonReturned | commonError | commonName | commonObjectType
        | commonModified | commonAccessed | commonFlags | commonFileID
    request.dirattr = directoryMountStatus
    request.fileattr = fileLinkCount | fileAllocated | fileLength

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

extension timespec {
    var nanoseconds: Int64 { Int64(tv_sec) * 1_000_000_000 + Int64(tv_nsec) }
}

extension Fingerprint {
    init(file info: stat) {
        self.init(device: info.st_dev, inode: info.st_ino, size: Int64(info.st_blocks) * 512, modified: info.st_mtimespec.nanoseconds)
    }
}

/// Attributes are packed in the order of their bits, 4-byte aligned, after the length and the returned set.
private func parse(_ start: UnsafeRawPointer) -> DirectoryEntry {
    var field = start + MemoryLayout<UInt32>.size
    func take<T>(_ type: T.Type) -> T {
        defer { field += MemoryLayout<T>.size }
        return field.loadUnaligned(as: type)
    }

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
    if returned.commonattr & commonModified != 0 { entry.modified = take(timespec.self).nanoseconds }
    if returned.commonattr & commonAccessed != 0 { entry.accessed = take(timespec.self).nanoseconds }
    if returned.commonattr & commonFlags != 0 { entry.flags = take(UInt32.self) }
    if returned.commonattr & commonFileID != 0 { entry.inode = take(UInt64.self) }
    if returned.dirattr & directoryMountStatus != 0 {
        entry.isMountPoint = take(UInt32.self) & UInt32(DIR_MNTSTATUS_MNTPOINT) != 0
    }
    if returned.fileattr & fileLinkCount != 0 { entry.links = take(UInt32.self) }
    if returned.fileattr & fileAllocated != 0 { entry.allocated = take(Int64.self) }
    if returned.fileattr & fileLength != 0 { entry.length = take(Int64.self) }
    return entry
}

/// What a walk learned about a folder and everything inside it.
struct Subtree: Sendable {
    /// Allocated bytes. A hard-linked file counts once per scan.
    var size: Int64 = 0
    /// Allocated bytes with a hard-linked file counted at each of its names, so that the total does not depend on
    /// what else the scan read first.
    var allocated: Int64 = 0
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
    /// What the helper read, when the owner's account could not read the folder.
    var listing: Listing?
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
    /// Files another detector reported, by inode. The walk leaves them alone like a skipped folder.
    var skipFiles: Set<UInt64> = []
    /// Called for each file the walk counts, with the folder that holds it.
    var file: (@Sendable (_ folder: String, _ entry: DirectoryEntry) -> Void)?
    /// Called after each folder is read, with the number of entries it held.
    var examined: @Sendable (_ count: Int, _ path: String) -> Void = { _, _ in }
    /// Called for each folder outside a package once its subfolders are done. It may clear `complete`.
    var finish: (@Sendable (_ tree: inout Subtree, _ directory: WalkedDirectory) -> Void)?
    /// Activity before this, in nanoseconds since 1970, makes a file old.
    var cutoff = Int64.min
    /// A detector that walks files another detector sizes passes a set of its own, so it takes no bytes from that one.
    var links = HardLinks()
    var parallel = true
    /// The only disk a walk may start on. Nil allows any.
    var device: Int32?
    /// In admin mode, reads what the owner's account cannot.
    var helper: (any AdminHelper)?

    /// The state of the item a walk starts from, with what the helper read of it when the owner's account could not.
    /// Nil when the scan leaves it alone: it is missing, a link or behind one, a cloud placeholder, or on another disk.
    func start(_ path: String, deep: Bool = true) -> (info: stat, listing: Listing?)? {
        var info = stat()
        var listing: Listing?
        if fstatat(AT_FDCWD, path, &info, AT_SYMLINK_NOFOLLOW_ANY) != 0 {
            var error = errno
            if isDenied(error), let listed = helper?.walk(path, device: device, deep: deep) {
                listing = listed
                if let item = listed.item { info = item.info } else { error = listed.error }
            }
            guard listing?.item != nil else {
                if error != ENOENT && error != ENOTDIR && error != ELOOP { note(path, reason(error, asAdministrator: listing != nil)) }
                return nil
            }
        }
        guard info.st_mode & S_IFMT != S_IFLNK, info.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
        if let device, info.st_dev != device {
            note(path, "On another disk")
            return nil
        }
        return (info, listing)
    }

    /// Reads a folder's entries: from `listing` when the helper already read it, from disk, or else through the helper.
    /// Returns the `errno` that ended the read, ENOENT for a folder the helper did not enter, and what the helper read.
    func read(_ path: String, listing: Listing?, deep: Bool, _ body: (DirectoryEntry) -> Void) -> (error: Int32, listing: Listing?) {
        var listing = listing
        if listing == nil {
            let descriptor = openFolder(path)
            if descriptor >= 0 {
                defer { close(descriptor) }
                return (readEntries(descriptor, body), nil)
            }
            let error = errno
            guard isDenied(error), let listed = helper?.walk(path, device: device, deep: deep) else { return (error, nil) }
            guard listed.item != nil else { return (listed.error, listed) }
            listing = listed
        }
        guard let folder = listing?.folders[path] else { return (ENOENT, listing) }
        for entry in folder.entries { entry.read(body) }
        return (folder.error, listing)
    }

    /// Calls `body` for each entry of a folder, and notes what cannot be read.
    func entries(of path: String, _ body: (DirectoryEntry) -> Void) {
        guard let start = start(path, deep: false) else { return }
        let (failure, listing) = read(path, listing: start.listing, deep: false) { entry in
            if entry.error == 0 {
                body(entry)
            } else {
                note(path + "/" + String(cString: entry.name), String(cString: strerror(entry.error)))
            }
        }
        if failure != 0 && failure != ENOENT { note(path, reason(failure, asAdministrator: listing != nil)) }
    }
}

/// Why a location could not be read. A password does not open what macOS privacy protection guards.
func reason(_ error: Int32, asAdministrator: Bool) -> String {
    let reason = String(cString: strerror(error))
    return asAdministrator && error == EPERM ? reason + ", even as administrator. Only Full Disk Access opens it" : reason
}

/// Folders the Finder shows as one item, whether or not the app that owns the type is installed.
let packageExtensions: Set<String> = [
    "app", "bundle", "framework", "plugin", "kext", "appex", "xpc", "prefpane", "qlgenerator", "mdimporter",
    "saver", "component", "photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle",
    "logicx", "band", "xcodeproj", "xcworkspace", "xcarchive", "dsym", "docset", "playground", "rtfd",
    "sparsebundle", "vmwarevm", "pvm", "utm", "pkg", "mpkg", "download",
]

func isPackage(name: String) -> Bool {
    guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
    let ext = name[name.index(after: dot)...].lowercased()
    return packageExtensions.contains(ext) || isRegisteredPackage(ext)
}

/// A home folder is never a package, whatever its owner is called, as in `/Users/jane.key`.
func isPackage(name: String, in parent: String) -> Bool {
    parent != "/Users" && isPackage(name: name)
}

/// True when the folder is a package or lies inside one.
func isInsidePackage(_ path: String) -> Bool {
    let (parent, name) = split(path)
    return path != "/" && (isPackage(name: name, in: parent) || isInsidePackage(parent))
}

extension ProtectedLocations {
    /// Why the scan does not walk a folder the owner chose, or nil when it does.
    func refusal(of root: String) -> String? {
        if covers(root) { return "HD Janitor never scans this folder" }
        return isInsidePackage(root) ? "Part of a package, which counts as one item" : nil
    }
}

private let registeredPackages = OSAllocatedUnfairLock(initialState: [String: Bool]())

/// Whether macOS or an app on this Mac declares the extension as a package. Looked up once per extension.
private func isRegisteredPackage(_ ext: String) -> Bool {
    if let known = registeredPackages.withLock({ $0[ext] }) { return known }
    let isPackage = UTType(filenameExtension: ext, conformingTo: .package)?.isDeclared == true
    registeredPackages.withLock { $0[ext] = isPackage }
    return isPackage
}

/// Walks the folder at `path` and returns its totals. Subfolders are walked concurrently when `rules.parallel` is set.
/// `modified` is the folder's own modification time, which counts as activity inside it.
/// Each call blocks only for short metadata reads, so the concurrency pool's width bounds the workers.
/// `listing` holds what the helper read of the folder, when the owner's account could not read it.
@concurrent
func walk(_ path: String, modified: Int64, insidePackage: Bool = false, rules: WalkRules, listing: Listing? = nil) async -> Subtree {
    var tree = Subtree(latestActivity: modified, latestModification: modified)
    guard !Task.isCancelled else {
        tree.complete = false
        return tree
    }

    var folders: [WalkedFolder] = []
    var oldFileBytes: Int64 = 0
    var count = 0
    let prefix = path == "/" ? "/" : path + "/"
    let (failure, listing) = rules.read(path, listing: listing, deep: true) { entry in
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
                isPackage: isPackage(name: name, in: path), tree: Subtree()))
        case .file:
            if entry.isPlaceholder || ProtectedLocations.isRestricted(entry.flags) || rules.skipFiles.contains(entry.inode) {
                tree.complete = false
                return
            }
            rules.file?(path, entry)
            let bytes = entry.links > 1 && !rules.links.isFirstSighting(entry.inode) ? 0 : entry.allocated
            let activity = max(entry.modified, entry.accessed)
            tree.size += bytes
            tree.allocated += entry.allocated
            tree.latestActivity = max(tree.latestActivity, activity)
            tree.latestModification = max(tree.latestModification, entry.modified)
            if activity < rules.cutoff { oldFileBytes += bytes }
        case .symlink, .other:
            tree.size += entry.allocated
            tree.allocated += entry.allocated
            tree.latestActivity = max(tree.latestActivity, entry.modified)
            tree.latestModification = max(tree.latestModification, entry.modified)
        }
    }
    if failure != 0 {
        if failure != ENOENT { rules.note(path, reason(failure, asAdministrator: listing != nil)) }
        tree.complete = false
    }
    rules.examined(count, path)

    if rules.parallel && folders.count > 1 {
        await withTaskGroup(of: (Int, Subtree).self) { group in
            for (index, folder) in folders.enumerated() {
                group.addTask {
                    (index, await walk(folder.path, modified: folder.modified,
                                       insidePackage: insidePackage || folder.isPackage, rules: rules, listing: listing))
                }
            }
            for await (index, subtree) in group { folders[index].tree = subtree }
        }
    } else {
        for index in folders.indices {
            let folder = folders[index]
            folders[index].tree = await walk(
                folder.path, modified: folder.modified, insidePackage: insidePackage || folder.isPackage, rules: rules, listing: listing)
        }
    }

    for folder in folders {
        let subtree = folder.tree
        tree.size += subtree.size
        tree.allocated += subtree.allocated
        tree.latestActivity = max(tree.latestActivity, subtree.latestActivity)
        tree.latestModification = max(tree.latestModification, subtree.latestModification)
        tree.complete = tree.complete && subtree.complete
    }
    if !insidePackage, let finish = rules.finish {
        finish(&tree, WalkedDirectory(path: path, folders: folders, oldFileBytes: oldFileBytes, listing: listing))
    }
    return tree
}

/// The identity and totals of one item.
struct WalkedItem: Sendable {
    var fingerprint: Fingerprint
    /// Allocated bytes. A hard-linked file counts once per scan.
    var size: Int64
    var latestActivity: Int64
    var complete: Bool
}

/// Nil when the item is not a file or folder, when `rules` skip it, or when a walk may not start there.
func measure(_ path: String, rules: WalkRules) async -> WalkedItem? {
    guard let (info, listing) = rules.start(path), !rules.skip(path, info.st_flags) else { return nil }
    let kind = info.st_mode & S_IFMT
    guard kind == S_IFDIR || kind == S_IFREG else { return nil }
    let modified = info.st_mtimespec.nanoseconds
    var tree = Subtree()
    if kind == S_IFDIR {
        tree = await walk(path, modified: modified, rules: rules, listing: listing)
    } else {
        tree.allocated = Int64(info.st_blocks) * 512
        tree.size = info.st_nlink > 1 && !rules.links.isFirstSighting(info.st_ino) ? 0 : tree.allocated
        tree.latestActivity = max(modified, info.st_atimespec.nanoseconds)
        tree.latestModification = modified
    }
    return WalkedItem(
        fingerprint: Fingerprint(device: info.st_dev, inode: info.st_ino, size: tree.allocated, modified: tree.latestModification),
        size: tree.size, latestActivity: tree.latestActivity, complete: tree.complete)
}

/// The files directly inside the folder whose activity is before `cutoff`, read again only when they form a finding.
func oldFiles(in directory: WalkedDirectory, cutoff: Int64, device: Int32, skipping: Set<UInt64>, rules: WalkRules) -> [(name: String, activity: Int64, fingerprint: Fingerprint)] {
    var files: [(name: String, activity: Int64, fingerprint: Fingerprint)] = []
    _ = rules.read(directory.path, listing: directory.listing, deep: false) { entry in
        let activity = max(entry.modified, entry.accessed)
        guard entry.kind == .file, entry.error == 0, !entry.isPlaceholder, !ProtectedLocations.isRestricted(entry.flags),
              activity < cutoff, !skipping.contains(entry.inode) else { return }
        files.append((String(cString: entry.name), activity,
                      Fingerprint(device: device, inode: entry.inode, size: entry.allocated, modified: entry.modified)))
    }
    return files
}
