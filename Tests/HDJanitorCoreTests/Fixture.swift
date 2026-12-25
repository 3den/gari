import Foundation
import os
@testable import HDJanitorCore

/// A throwaway tree under the temporary directory, removed when the fixture is released.
/// A test cannot make a cloud placeholder, so placeholder tests set the `SF_DATALESS` flag on an entry instead.
final class Fixture {
    let root: String

    /// Outside the temporary folder, where a launch item that names a fixture is no indicator of malware.
    static let buildFolder = URL(filePath: #filePath).appending(path: "../../../.build/fixtures").standardized

    init(in folder: URL = FileManager.default.temporaryDirectory) throws {
        let url = folder.appending(path: "hdjanitor-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        root = realPath(url.path(percentEncoded: false))
    }

    deinit {
        // Unreadable and read-only folders made by a test must open up before they can be removed.
        if let paths = FileManager.default.enumerator(atPath: root) {
            for case let relative as String in paths { chmod(root + "/" + relative, 0o755) }
        }
        try? FileManager.default.removeItem(atPath: root)
    }

    func path(_ relative: String) -> String {
        relative.isEmpty ? root : root + "/" + relative
    }

    func url(_ relative: String) -> URL {
        URL(filePath: path(relative))
    }

    @discardableResult
    func folder(_ relative: String) throws -> String {
        try FileManager.default.createDirectory(atPath: path(relative), withIntermediateDirectories: true)
        return path(relative)
    }

    /// Writes a file of `bytes` bytes, creating the folders above it.
    @discardableResult
    func file(_ relative: String, bytes: Int = 5000) throws -> String {
        try folder(split(relative).parent == "/" ? "" : (relative as NSString).deletingLastPathComponent)
        try Data(repeating: 0x5a, count: bytes).write(to: url(relative))
        return path(relative)
    }

    @discardableResult
    func plist(_ relative: String, _ content: [String: Any]) throws -> String {
        try folder((relative as NSString).deletingLastPathComponent)
        try PropertyListSerialization.data(fromPropertyList: content, format: .binary, options: 0).write(to: url(relative))
        return path(relative)
    }

    /// An app bundle that holds nothing but its identity.
    func app(_ relative: String, id: String) throws {
        try plist(relative + "/Contents/Info.plist", ["CFBundleIdentifier": id])
    }

    /// Sets the access and modification times of the item, and of everything inside it, to `days` ago.
    func age(_ relative: String = "", days: Int) {
        let seconds = Int(Date.now.timeIntervalSince1970) - days * 86400
        let times = [timeval(tv_sec: seconds, tv_usec: 0), timeval(tv_sec: seconds, tv_usec: 0)]
        var paths = [path(relative)]
        if let inside = FileManager.default.enumerator(atPath: path(relative)) {
            for case let name as String in inside { paths.append(path(relative) + "/" + name) }
        }
        // Deepest first, so that nothing touches a folder after its times are set.
        for path in paths.reversed() { lutimes(path, times) }
    }

    /// The bytes allocated to one item, as `du` counts them.
    static func allocated(_ path: String) -> Int64 {
        var info = stat()
        return lstat(path, &info) == 0 ? Int64(info.st_blocks) * 512 : -1
    }

    /// A scanner whose home is this fixture and whose Applications folder is `Apps` inside it.
    func scanner(_ detectors: [any Detector]) -> DiskScanner {
        DiskScanner(detectors: detectors, home: url(""), applications: url("Apps"), openFiles: { OpenFiles() })
    }
}

struct ScanResult {
    var findings: [Finding] = []
    var notes: [ScanNote] = []

    /// Finding paths relative to `root`, sorted. A grouped finding shows its folder with `/*`.
    func paths(under root: String) -> [String] {
        findings.map { String($0.id.split(separator: ":", maxSplits: 1)[1].dropFirst(root.count + 1)) }.sorted()
    }
}

extension DiskScanner {
    func run(_ options: ScanOptions, helper: (any AdminHelper)? = nil) async throws -> ScanResult {
        var result = ScanResult()
        for await event in try scan(options, helper: helper) {
            switch event {
            case .finding(let finding): result.findings.append(finding)
            case .note(let note): result.notes.append(note)
            default: break
            }
        }
        return result
    }
}

extension ScanOptions {
    /// Options for small fixture trees: any size counts.
    static func fixture(_ scope: ScanScope) -> ScanOptions {
        var options = ScanOptions()
        options.scope = scope
        options.heavyItemMinimum = 1
        options.cacheMinimum = 1
        return options
    }
}

func finding(_ path: String, size: Int64, items: [String]? = nil) -> Finding {
    let print = Fingerprint(device: 0, inode: 0, size: size, modified: 0)
    return Finding(id: "stub:" + path, category: .cache, items: (items ?? [path]).map { FindingItem(url: URL(filePath: $0), fingerprint: print) },
                   size: size, risk: .safe, reason: "", detector: "stub", needsAdmin: false)
}

/// Reports one finding and one note, then runs until the scan is cancelled, or for ten seconds when that fails.
struct EndlessDetector: Detector {
    let id = "endless"
    let title = "Endless"
    let sawCancellation = OSAllocatedUnfairLock(initialState: false)

    func scan(_ context: ScanContext) async {
        context.report(finding("/found", size: 1))
        context.note("/unreadable", "Permission denied")
        try? await Task.sleep(for: .seconds(10))
        sawCancellation.withLock { $0 = Task.isCancelled }
    }
}

/// Polls until the condition holds. The test's time limit ends a wait that never does.
@MainActor
func wait(until condition: @MainActor () -> Bool) async throws {
    while !condition() { try await Task.sleep(for: .milliseconds(5)) }
}
