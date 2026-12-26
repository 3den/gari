import CryptoKit
import Foundation
import os

/// Reports files with the same content. One copy of each set is kept.
public struct DuplicateDetector: Detector {
    public let id = "duplicates"
    public let title = "Duplicates"
    let protected: ProtectedLocations?

    /// `protected` defaults to the standard tables for the scanned home folder.
    public init(protected: ProtectedLocations? = nil) {
        self.protected = protected
    }

    /// One file, with every name the walk found for it. Hard links to it are names, not copies.
    private struct Copy: Sendable {
        var paths: [String] = []
        var inode: UInt64
        var links: UInt32
        var length: Int64
    }

    public func scan(_ context: ScanContext) async {
        let home = context.home
        let protected = protected ?? .standard(home: home)
        let roots = context.options.scope.roots(home: home).filter { root in
            guard !isInside(root, home + "/Library"), !isInside(root, home + "/.Trash") else { return false }
            guard let refusal = protected.refusal(of: root) else { return true }
            context.note(root, refusal)
            return false
        }
        guard !roots.isEmpty else { return }

        let found = OSAllocatedUnfairLock(initialState: [Int64: [UInt64: Copy]]())
        var rules = context.walkRules()
        // The detectors that report a linked file's bytes decide which of its names counts.
        rules.links = HardLinks()
        rules.skip = { path, flags in
            if roots.contains(path) { return false }
            let (parent, name) = split(path)
            return name.hasPrefix(".") || generatedFolders.contains(name) || path == home + "/Library"
                || isPackage(name: name, in: parent) || protected.isNeverEntered(path, flags: flags)
        }
        rules.file = { [minimum = context.options.duplicateMinimum] folder, entry in
            guard Self.isCandidate(entry, minimum: minimum) else { return }
            let path = (folder == "/" ? "/" : folder + "/") + String(cString: entry.name)
            let file = Copy(inode: entry.inode, links: entry.links, length: entry.length)
            found.withLock { $0[file.length, default: [:]][file.inode, default: file].paths.append(path) }
        }
        for root in roots { _ = await measure(root, rules: rules) }

        // A file's bytes count toward at most one finding, and a kept copy must not go with another finding.
        let listed = Set(await context.items(reportedBy: ["apps", "caches", "leftovers", "malware", "unused"]).map(\.path))
        func isListed(_ path: String) -> Bool {
            path != "/" && (listed.contains(path) || isListed(split(path).parent))
        }
        var sets = found.withLock { $0 }.values.filter { $0.count > 1 }
            .map { $0.values.filter { !$0.paths.contains(where: isListed) } }.filter { $0.count > 1 }
        sets = await narrow(sets, context: context) { Self.digest($0, edgesOnly: true) }
        sets = await narrow(sets, context: context) { Self.digest($0, edgesOnly: false) }
        guard !Task.isCancelled else { return }
        for copies in sets { report(copies, context: context) }
    }

    /// A cloud placeholder is never one, because reading it would download it.
    static func isCandidate(_ entry: DirectoryEntry, minimum: Int64) -> Bool {
        entry.kind == .file && !entry.isPlaceholder && entry.length >= minimum
    }

    /// Splits each set by digest, reading a few files at a time, and drops the files that match no other.
    private func narrow(_ sets: [[Copy]], context: ScanContext,
                        by digest: @escaping @Sendable (Copy) -> SHA256.Digest?) async -> [[Copy]] {
        var work = sets.indices.lazy.flatMap { index in sets[index].map { (index, $0) } }.makeIterator()
        var matching = sets.map { _ in [SHA256.Digest: [Copy]]() }
        await withTaskGroup(of: (Int, Copy, SHA256.Digest?).self) { group in
            func addNext() {
                guard !Task.isCancelled, let (index, copy) = work.next() else { return }
                group.addTask { (index, copy, digest(copy)) }
            }
            for _ in 0..<4 { addNext() }
            for await (index, copy, digest) in group {
                if let digest {
                    matching[index][digest, default: []].append(copy)
                } else if !Task.isCancelled {
                    context.note(copy.paths[0], "Could not be read, or changed during the scan")
                }
                addNext()
            }
        }
        return matching.flatMap(\.values).filter { $0.count > 1 }
    }

    /// Hashes the first and last block, or the whole file. Nil when the file cannot be read or is no longer the one the walk saw.
    private static func digest(_ copy: Copy, edgesOnly: Bool) -> SHA256.Digest? {
        readFile(copy.paths[0]) { descriptor, info in
            guard info.st_ino == copy.inode, info.st_size == copy.length else { return nil }
            // Hashing many gigabytes must not push everything else out of the disk cache.
            _ = fcntl(descriptor, F_NOCACHE, 1)
            let block: Int64 = edgesOnly ? 1 << 16 : 1 << 20
            let offsets = edgesOnly
                ? [0, max(0, copy.length - block)] : Array(stride(from: 0, to: copy.length, by: Int64.Stride(block)))
            var hash = SHA256()
            let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: Int(block), alignment: 1 << 14)
            defer { buffer.deallocate() }
            for offset in offsets {
                guard !Task.isCancelled, let count = read(descriptor, at: offset, into: buffer) else { return nil }
                hash.update(bufferPointer: UnsafeRawBufferPointer(rebasing: buffer[..<count]))
            }
            var after = stat()
            guard fstat(descriptor, &after) == 0, after.st_size == info.st_size,
                  after.st_mtimespec.nanoseconds == info.st_mtimespec.nanoseconds else { return nil }
            return hash.finalize()
        }
    }

    /// Keeps the copy outside Downloads when there is one, then the earliest created, then the one with the shortest path.
    private func report(_ copies: [Copy], context: ScanContext) {
        let downloads = context.home + "/Downloads"
        func order(_ path: String) -> (Int, Int, String) { (isInside(path, downloads) ? 1 : 0, path.count, path) }
        var ranked = copies.compactMap { copy -> (copy: Copy, info: stat)? in
            var copy = copy
            copy.paths.sort { order($0) < order($1) }
            var info = stat()
            guard lstat(copy.paths[0], &info) == 0, info.st_ino == copy.inode else { return nil }
            return (copy, info)
        }
        ranked.sort { first, second in
            let (a, b) = (order(first.copy.paths[0]), order(second.copy.paths[0]))
            return (a.0, first.info.st_birthtimespec.nanoseconds, a.1, a.2) < (b.0, second.info.st_birthtimespec.nanoseconds, b.1, b.2)
        }
        guard let kept = ranked.first?.copy else { return }
        // Removing some names of a linked file frees nothing, so all of them must be known.
        let others = ranked.dropFirst().filter { $0.copy.paths.count == Int($0.copy.links) }
        let items = others.flatMap { other in
            other.copy.paths.map { FindingItem(url: URL(filePath: $0), fingerprint: Fingerprint(file: other.info)) }
        }
        guard !items.isEmpty else { return }
        context.report(Finding(
            id: "duplicate:" + kept.paths[0], category: .duplicate, items: items, related: kept.paths.map { URL(filePath: $0) },
            size: others.reduce(0) { $0 + Fingerprint(file: $1.info).size },
            lastUsed: others.map { max($0.info.st_mtimespec.nanoseconds, $0.info.st_atimespec.nanoseconds) }.max().map(Date.init(nanoseconds:)),
            risk: items.allSatisfy { isInside($0.path, context.home) } ? .review : .caution,
            reason: "Same content as " + displayPath(URL(filePath: kept.paths[0]), home: URL(filePath: context.home)),
            detector: id, needsAdmin: items.contains { context.needsAdmin($0.path) }))
    }
}
