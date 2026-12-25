import Darwin
import Foundation

/// What admin mode asks of the helper, one JSON line each. Paths are fields of their own and never pass through a shell.
public enum HelperRequest: Codable, Sendable, Hashable {
    /// The item's metadata and, for a folder, that of everything inside it under the walk rules, or only its own entries
    /// when `deep` is false. With a device, the walk starts only on that disk.
    case walk(path: String, device: Int32?, deep: Bool)
    /// The bytes of a property list of at most `limit` bytes.
    case propertyList(path: String, limit: Int)
    /// What every process but the app's has open or runs.
    case openFiles(excluding: Int32)
    /// Into the owner's `~/.Trash`, when the item still has this device and inode.
    case move(path: String, device: Int32, inode: UInt64)
}

public enum HelperResponse: Codable, Sendable {
    case walked(Listing)
    case propertyList(Data)
    case openFiles(OpenFiles?)
    case moved(path: String)
    case failed(errno: Int32)
}

/// Reads and moves as administrator for admin mode. Tests replace it.
public protocol AdminHelper: AnyObject, Sendable {
    /// Blocks until the answer comes, like a read from disk. Nil when the helper is gone or the answer cannot be read.
    func send(_ request: HelperRequest) -> HelperResponse?
    /// Ends the helper.
    func stop()
}

/// What the helper read of an item: its own state, and the entries of each folder inside that it entered.
public struct Listing: Codable, Sendable {
    struct State: Codable, Sendable {
        var device: Int32
        var inode: UInt64
        var mode: UInt16
        var flags: UInt32
        var links: UInt16
        var blocks: Int64
        var modified: Int64
        var accessed: Int64

        init(_ info: stat) {
            (device, inode, mode, flags) = (info.st_dev, info.st_ino, info.st_mode, info.st_flags)
            (links, blocks, modified, accessed) = (info.st_nlink, info.st_blocks, info.st_mtimespec.nanoseconds, info.st_atimespec.nanoseconds)
        }

        var info: stat {
            var info = stat()
            (info.st_dev, info.st_ino, info.st_mode, info.st_flags) = (device, inode, mode, flags)
            (info.st_nlink, info.st_blocks) = (links, blocks)
            info.st_mtimespec = timespec(tv_sec: Int(modified / 1_000_000_000), tv_nsec: Int(modified % 1_000_000_000))
            info.st_atimespec = timespec(tv_sec: Int(accessed / 1_000_000_000), tv_nsec: Int(accessed % 1_000_000_000))
            return info
        }
    }

    struct Entry: Codable, Sendable {
        var name: String
        var kind: DirectoryEntry.Kind
        var flags: UInt32
        var allocated: Int64
        var length: Int64
        var modified: Int64
        var accessed: Int64
        var links: UInt32
        var inode: UInt64
        var isMountPoint: Bool
        var error: Int32

        init(_ entry: DirectoryEntry) {
            name = String(cString: entry.name)
            (kind, flags, allocated, length) = (entry.kind, entry.flags, entry.allocated, entry.length)
            (modified, accessed, links, inode) = (entry.modified, entry.accessed, entry.links, entry.inode)
            (isMountPoint, error) = (entry.isMountPoint, entry.error)
        }

        /// Hands the entry on as a walk reads one from disk.
        func read(_ body: (DirectoryEntry) -> Void) {
            name.withCString { name in
                body(DirectoryEntry(name: name, kind: kind, flags: flags, allocated: allocated, length: length, modified: modified,
                                    accessed: accessed, links: links, inode: inode, isMountPoint: isMountPoint, error: error))
            }
        }
    }

    struct Folder: Codable, Sendable {
        var entries: [Entry] = []
        /// The `errno` that ended the read, or 0.
        var error: Int32 = 0
    }

    /// Nil when the item could not be read, with `error` set.
    var item: State?
    var error: Int32 = 0
    /// By path. A folder the helper did not enter is missing.
    var folders: [String: Folder] = [:]

    init(error: Int32) {
        self.error = error
    }

    init(item: State) {
        self.item = item
    }
}

/// The helper's own work: it runs as administrator, so it keeps every rule of the scan and the Trash move itself.
public struct Helper: Sendable {
    let home: String
    let protected: ProtectedLocations

    /// `home` is the owner's, whose Trash takes what moves. `protected` defaults to the standard tables for it.
    public init(home: String, protected: ProtectedLocations? = nil) {
        self.home = home
        self.protected = protected ?? .standard(home: home)
    }

    /// The owner's home, from the account `sudo` names. Nil when `sudo` did not start this process.
    public static func ownersHome() -> String? {
        guard let uid = ProcessInfo.processInfo.environment["SUDO_UID"].flatMap(uid_t.init), let account = getpwuid(uid)
        else { return nil }
        return realPath(String(cString: account.pointee.pw_dir))
    }

    public func answer(_ request: HelperRequest) async -> HelperResponse {
        if case .openFiles(let app) = request { return .openFiles(await OpenFiles.snapshot(excluding: app)) }
        return answerFromDisk(request)
    }

    /// Every answer but the open-file snapshot.
    func answerFromDisk(_ request: HelperRequest) -> HelperResponse {
        switch request {
        case .walk(let path, let device, let deep):
            guard mayRead(path) else { return .failed(errno: EPERM) }
            return .walked(listing(path, device: device, deep: deep))
        case .propertyList(let path, let limit):
            guard mayRead(path) else { return .failed(errno: EPERM) }
            return readSmallFile(path, limit: limit).map(HelperResponse.propertyList) ?? .failed(errno: errno)
        case .openFiles:
            return .failed(errno: EINVAL)
        case .move(let path, let device, let inode):
            return move(path, device: device, inode: inode)
        }
    }

    /// Never a never-entered location, but the cache and log locations of another user's home, which admin mode reads.
    private func mayRead(_ path: String) -> Bool {
        !protected.covers(path) || protected.isInOtherUsersCache(path, orItsFolder: true)
    }

    private func listing(_ path: String, device: Int32?, deep: Bool) -> Listing {
        var info = stat()
        guard fstatat(AT_FDCWD, path, &info, AT_SYMLINK_NOFOLLOW_ANY) == 0 else { return Listing(error: errno) }
        var listing = Listing(item: .init(info))
        // The client notes a link, a placeholder, or another disk, as it does for what it reads itself.
        guard info.st_mode & S_IFMT == S_IFDIR, info.st_flags & UInt32(SF_DATALESS) == 0, device.map({ $0 == info.st_dev }) ?? true
        else { return listing }
        var pending = [path]
        while let folder = pending.popLast() {
            var read = Listing.Folder()
            let descriptor = openFolder(folder)
            if descriptor < 0 {
                read.error = errno
            } else {
                let prefix = folder == "/" ? "/" : folder + "/"
                read.error = readEntries(descriptor) { entry in
                    read.entries.append(Listing.Entry(entry))
                    guard deep, entry.error == 0, entry.kind == .directory, !entry.isMountPoint, !entry.isPlaceholder else { return }
                    let child = prefix + String(cString: entry.name)
                    if !protected.isNeverEntered(child, flags: entry.flags) { pending.append(child) }
                }
                close(descriptor)
            }
            listing.folders[folder] = read
        }
        return listing
    }

    /// Renames the item into the owner's Trash under a name nothing there has, so nothing is overwritten.
    private func move(_ path: String, device: Int32, inode: UInt64) -> HelperResponse {
        let (parent, name) = split(path)
        guard !protected.covers(path) || protected.isInOtherUsersCache(path, orItsFolder: false), !protected.isNeverWhole(path),
              !ProtectedLocations.isNeverListed(path), !isInside(home, path), !name.isEmpty
        else { return .failed(errno: EPERM) }
        // Folders opened without following a link, so that nothing on the way can be swapped for one.
        let from = openFolder(parent)
        guard from >= 0 else { return .failed(errno: errno) }
        defer { close(from) }
        let trash = home + "/.Trash"
        let to = openFolder(trash)
        guard to >= 0 else { return .failed(errno: errno) }
        defer { close(to) }
        var info = stat()
        guard fstatat(from, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return .failed(errno: errno) }
        guard info.st_mode & S_IFMT != S_IFLNK else { return .failed(errno: ELOOP) }
        guard info.st_dev == device, info.st_ino == inode else { return .failed(errno: ESTALE) }
        let dot = name.lastIndex(of: ".").flatMap { $0 == name.startIndex ? nil : $0 } ?? name.endIndex
        for attempt in 1...1000 {
            let candidate = attempt == 1 ? name : name[..<dot] + " \(attempt)" + name[dot...]
            if renameatx_np(from, name, to, candidate, UInt32(RENAME_EXCL)) == 0 { return .moved(path: trash + "/" + candidate) }
            if errno != EEXIST { return .failed(errno: errno) }
        }
        return .failed(errno: EEXIST)
    }
}

extension AdminHelper {
    func walk(_ path: String, device: Int32?, deep: Bool) -> Listing? {
        if case .walked(let listing) = send(.walk(path: path, device: device, deep: deep)) { listing } else { nil }
    }

    func openFiles() -> OpenFiles? {
        if case .openFiles(let open) = send(.openFiles(excluding: getpid())) { open } else { nil }
    }
}
