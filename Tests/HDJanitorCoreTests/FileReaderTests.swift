import Foundation
import Testing
@testable import HDJanitorCore

struct FileReaderTests {
    let fixture: Fixture

    init() throws {
        fixture = try Fixture()
    }

    private func times(_ path: String) -> (accessed: Int64, modified: Int64) {
        var info = stat()
        lstat(path, &info)
        return (info.st_atimespec.nanoseconds, info.st_mtimespec.nanoseconds)
    }

    private func firstByte(_ path: String) -> UInt8? {
        readFile(path) { descriptor, _ in
            var byte: UInt8 = 0
            return withUnsafeMutableBytes(of: &byte) { read(descriptor, at: 0, into: $0) } == 1 ? byte : nil
        }
    }

    @Test func readingChangesNeitherTime() throws {
        let path = try fixture.file("old.bin")
        // An ordinary read refreshes an access time that is older than the modification time, as here.
        let seconds = Int(Date.now.timeIntervalSince1970) - 300 * 86400
        lutimes(path, [timeval(tv_sec: seconds, tv_usec: 0), timeval(tv_sec: seconds + 10, tv_usec: 0)])
        let before = times(path)

        #expect(firstByte(path) == 0x5a)

        #expect(times(path) == before)
    }

    @Test func readingRestoresTheThreadsPolicies() throws {
        let path = try fixture.file("a.bin")
        func policies() -> [Int32] {
            [IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_TYPE_VFS_ATIME_UPDATES].map { getiopolicy_np($0, IOPOL_SCOPE_THREAD) }
        }
        let before = policies()

        let during = readFile(path) { _, _ in policies() }

        #expect(during == [IOPOL_MATERIALIZE_DATALESS_FILES_OFF, IOPOL_ATIME_UPDATES_OFF])
        #expect(policies() == before)
    }

    @Test func linkFolderPipeAndMissingFileAreNotRead() throws {
        let file = try fixture.file("real/a.bin")
        try FileManager.default.createSymbolicLink(atPath: fixture.path("link.bin"), withDestinationPath: file)
        try FileManager.default.createSymbolicLink(atPath: fixture.path("linked"), withDestinationPath: fixture.path("real"))
        mkfifo(fixture.path("pipe"), 0o644)

        #expect(firstByte(file) != nil)
        for path in ["link.bin", "linked/a.bin", "real", "pipe", "missing"] {
            #expect(firstByte(fixture.path(path)) == nil)
        }
    }

    @Test func propertyListOverTheLimitIsNotRead() throws {
        let path = try fixture.plist("a.plist", ["key": "value"])
        let size = try #require(FileManager.default.attributesOfItem(atPath: path)[.size] as? Int)

        #expect(readPropertyList(path, limit: size)?["key"] as? String == "value")
        #expect(readPropertyList(path, limit: size - 1) == nil)
    }

    @Test func fileThatIsNotADictionaryIsNotAPropertyList() throws {
        try fixture.file("garbage.plist")
        try PropertyListSerialization.data(fromPropertyList: ["a"], format: .xml, options: 0).write(to: fixture.url("array.plist"))

        #expect(readPropertyList(fixture.path("garbage.plist"), limit: 10_000) == nil)
        #expect(readPropertyList(fixture.path("array.plist"), limit: 10_000) == nil)
    }
}
