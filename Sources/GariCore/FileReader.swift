import Darwin
import Foundation
import Security

// The only code that reads file contents. Scanned content is data: it is parsed, checked for a signature, or hashed, never run or unpacked.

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

/// True when both are regular files with the same bytes. Each is read as `readFile` reads: no link followed, nothing
/// downloaded, no access time changed.
func sameContent(_ first: String, _ second: String) -> Bool {
    readFile(first) { one, oneInfo in
        readFile(second) { other, otherInfo in
            guard oneInfo.st_size == otherInfo.st_size else { return false }
            // Comparing many gigabytes must not push everything else out of the disk cache.
            _ = fcntl(one, F_NOCACHE, 1)
            _ = fcntl(other, F_NOCACHE, 1)
            let buffers = (0..<2).map { _ in UnsafeMutableRawBufferPointer.allocate(byteCount: 1 << 20, alignment: 1 << 14) }
            defer { buffers.forEach { $0.deallocate() } }
            var offset: Int64 = 0
            while true {
                guard let count = read(one, at: offset, into: buffers[0]), read(other, at: offset, into: buffers[1]) == count,
                      memcmp(buffers[0].baseAddress, buffers[1].baseAddress, count) == 0 else { return false }
                if count == 0 { return true }
                offset += Int64(count)
            }
        }
    } ?? false
}

/// The bytes of a file of at most `limit` bytes. Nil, with `errno` set when the file could not be opened, otherwise.
func readSmallFile(_ path: String, limit: Int) -> Data? {
    readFile(path) { descriptor, info in
        guard info.st_size <= limit else { return nil }
        var data = Data(count: limit + 1)
        guard let count = data.withUnsafeMutableBytes({ read(descriptor, at: 0, into: $0) }), count <= limit else { return nil }
        return data.prefix(count)
    }
}

/// A property list of at most `limit` bytes whose top level is a dictionary. One the owner may not read comes from the
/// helper, which only reads it: it is parsed here.
func readPropertyList(_ path: String, limit: Int, helper: (any AdminHelper)? = nil) -> [String: Any]? {
    var data = readSmallFile(path, limit: limit)
    if data == nil, isDenied(errno), let helper, case .propertyList(let bytes) = helper.send(.propertyList(path: path, limit: limit)) {
        data = bytes
    }
    return data.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any]
}

enum CodeSigner {
    case unknown, unsigned, signed(String, apple: Bool)

    var description: String {
        switch self {
        case .unknown: "signer unknown"
        case .unsigned: "not signed"
        case .signed(let name, _): "signed by " + name
        }
    }

    var allowsRemoval: Bool {
        switch self {
        case .unsigned, .signed(_, apple: false): true
        default: false
        }
    }
}

/// Check the signature locally without running the program. Only a definite unsigned result counts as unsigned.
func codeSigner(of path: String, device: Int32) -> CodeSigner {
    guard path.hasPrefix("/"), !path.utf8.contains(0) else { return .unknown }
    return readFile(path) { _, info -> CodeSigner? in
        guard info.st_dev == device else { return nil }
        var code: SecStaticCode?
        var apple: SecRequirement?
        let flags: SecCSFlags = [.noNetworkAccess, SecCSFlags(rawValue: kSecCSDoNotValidateResources)]
        guard SecStaticCodeCreateWithPath(URL(filePath: path) as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("anchor apple" as CFString, [], &apple) == errSecSuccess, let apple else { return nil }
        let status = SecStaticCodeCheckValidity(code, flags, apple)
        if status == errSecCSUnsigned { return .unsigned }
        var signature: CFDictionary?
        guard status == errSecSuccess || status == errSecCSReqFailed,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &signature) == errSecSuccess,
              let certificates = (signature as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certificates.first, let name = SecCertificateCopySubjectSummary(leaf) else { return nil }
        return .signed(name as String, apple: status == errSecSuccess)
    } ?? .unknown
}
