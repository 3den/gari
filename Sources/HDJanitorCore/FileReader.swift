import Darwin
import Foundation

// The only code that reads file contents. Scanned content is data: it is parsed or hashed, never run or unpacked.

/// Opens a regular file and hands it to `body`. The read never follows a link anywhere in the path, never downloads a
/// cloud placeholder, and leaves the access time alone, which the unused rule depends on.
/// Returns nil, with `errno` set, when the file cannot be opened like that.
func readFile<T>(_ path: String, _ body: (_ descriptor: Int32, _ info: stat) -> T?) -> T? {
    // Thread policies, so nothing between setting and restoring them may suspend.
    let download = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
    let accessTime = getiopolicy_np(IOPOL_TYPE_VFS_ATIME_UPDATES, IOPOL_SCOPE_THREAD)
    guard setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0
    else { return nil }
    defer { _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, download) }
    guard setiopolicy_np(IOPOL_TYPE_VFS_ATIME_UPDATES, IOPOL_SCOPE_THREAD, IOPOL_ATIME_UPDATES_OFF) == 0 else { return nil }
    defer { _ = setiopolicy_np(IOPOL_TYPE_VFS_ATIME_UPDATES, IOPOL_SCOPE_THREAD, accessTime) }

    // Non-blocking, so that a pipe put in the file's place cannot hang the scan.
    let descriptor = open(path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
    guard descriptor >= 0 else { return nil }
    defer { close(descriptor) }
    var info = stat()
    guard fstat(descriptor, &info) == 0 else { return nil }
    guard info.st_mode & S_IFMT == S_IFREG, info.st_flags & UInt32(SF_DATALESS) == 0 else {
        errno = EINVAL
        return nil
    }
    return body(descriptor, info)
}

/// Fills as much of the buffer as the file holds from `offset` on. Nil when the read fails.
func read(_ descriptor: Int32, at offset: Int64, into buffer: UnsafeMutableRawBufferPointer) -> Int? {
    var filled = 0
    while filled < buffer.count {
        let count = pread(descriptor, buffer.baseAddress! + filled, buffer.count - filled, off_t(offset) + off_t(filled))
        if count < 0 {
            if errno == EINTR { continue }
            return nil
        }
        if count == 0 { break }
        filled += count
    }
    return filled
}

/// A property list of at most `limit` bytes whose top level is a dictionary.
func readPropertyList(_ path: String, limit: Int) -> [String: Any]? {
    let data: Data? = readFile(path) { descriptor, info in
        guard info.st_size <= limit else { return nil }
        var data = Data(count: limit + 1)
        guard let count = data.withUnsafeMutableBytes({ read(descriptor, at: 0, into: $0) }), count <= limit else { return nil }
        return data.prefix(count)
    }
    return data.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any]
}
