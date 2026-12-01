import Foundation
import os
import Testing
@testable import HDJanitorCore

struct FileWalkerTests {
    let fixture: Fixture

    init() throws {
        fixture = try Fixture()
    }

    private func walkRoot(parallel: Bool = true, rules: WalkRules = WalkRules()) async -> Subtree {
        var rules = rules
        rules.parallel = parallel
        return await walk(fixture.root, modified: 0, rules: rules)
    }

    @Test func sizeIsAllocatedNotLogical() async throws {
        let file = try fixture.file("data.bin", bytes: 5000)

        let tree = await walkRoot()

        #expect(tree.size == Fixture.allocated(file))
        #expect(tree.size != 5000, "5000 logical bytes occupy whole blocks on disk")
    }

    @Test func symbolicLinksAreNotFollowed() async throws {
        let outside = try Fixture()
        try outside.file("big.bin", bytes: 200_000)
        try fixture.file("small.bin", bytes: 100)
        try FileManager.default.createSymbolicLink(atPath: fixture.path("link"), withDestinationPath: outside.root)

        let tree = await walkRoot()

        #expect(tree.size == Fixture.allocated(fixture.path("small.bin")) + Fixture.allocated(fixture.path("link")))
    }

    @Test func hardLinkedFileCountsOnce() async throws {
        let file = try fixture.file("a/original.bin", bytes: 50_000)
        try fixture.folder("b")
        try FileManager.default.linkItem(atPath: file, toPath: fixture.path("b/link.bin"))

        let tree = await walkRoot()

        #expect(tree.size == Fixture.allocated(file))
    }

    @Test func unreadableFolderIsNotedAndLeavesTheTreeIncomplete() async throws {
        try fixture.file("open/file.bin")
        let locked = try fixture.folder("locked")
        chmod(locked, 0)
        let noted = OSAllocatedUnfairLock(initialState: [String]())
        var rules = WalkRules()
        rules.note = { path, _ in noted.withLock { $0.append(path) } }

        let tree = await walkRoot(rules: rules)

        #expect(noted.withLock { $0 } == [locked])
        #expect(tree.complete == false)
    }

    @Test func latestActivityIsTheNewestTimeInside() async throws {
        try fixture.file("old/deep/file.bin")
        fixture.age("old", days: 300)
        try fixture.file("old/deep/fresh.bin")

        let tree = await walkRoot()

        let age = Date.now.timeIntervalSince(Date(nanoseconds: tree.latestActivity))
        #expect(age < 3600)
    }

    @Test func serialAndParallelWalksAgree() async throws {
        for folder in 0..<8 {
            for file in 0..<5 { try fixture.file("d\(folder)/sub\(file % 2)/f\(file).bin", bytes: 1000 * (file + 1)) }
        }
        fixture.age(days: 10)

        let serial = await walkRoot(parallel: false)
        let parallel = await walkRoot(parallel: true)

        #expect(serial.size == parallel.size)
        #expect(serial.latestActivity == parallel.latestActivity)
        #expect(serial.latestModification == parallel.latestModification)
        #expect(serial.complete && parallel.complete)
    }

    @Test func sizeAgreesWithDu() async throws {
        try fixture.file("a/one.bin", bytes: 70_000)
        let two = try fixture.file("a/b/two.bin", bytes: 3)
        try FileManager.default.linkItem(atPath: two, toPath: fixture.path("a/two-link.bin"))
        try FileManager.default.createSymbolicLink(atPath: fixture.path("a/link"), withDestinationPath: two)

        let tree = await walkRoot()

        let du = Process()
        du.executableURL = URL(filePath: "/usr/bin/du")
        du.arguments = ["-sk", fixture.root]
        let output = Pipe()
        du.standardOutput = output
        try du.run()
        du.waitUntilExit()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let kilobytes = try #require(Int64(text.prefix { $0.isNumber }))
        #expect(tree.size / 1024 == kilobytes)
    }

    @Test func entriesUnderSystemIntegrityProtectionAreSkipped() async throws {
        var info = stat()
        try #require(lstat("/bin/ls", &info) == 0 && ProtectedLocations.isRestricted(info.st_flags))

        let tree = await walk("/bin", modified: 0, rules: WalkRules())

        #expect(tree.size == 0)
        #expect(tree.complete == false)
    }

    @Test func itemTheRulesSkipIsNotMeasured() async throws {
        let file = try fixture.file("cache/blob.bin")
        var rules = WalkRules()
        rules.skip = { path, _ in path == file }

        #expect(await measure(file, rules: rules) == nil)
        #expect(await measure(fixture.path("cache"), rules: WalkRules()) != nil)
    }

    @Test func itemBehindALinkIsNotMeasured() async throws {
        try fixture.file("real/cache/blob.bin")
        try FileManager.default.createSymbolicLink(atPath: fixture.path("link"), withDestinationPath: fixture.path("real"))

        #expect(await measure(fixture.path("link/cache"), rules: WalkRules()) == nil)
        #expect(await measure(fixture.path("link"), rules: WalkRules()) == nil)
        #expect(await measure(fixture.path("real/cache"), rules: WalkRules()) != nil)
    }

    // The last two come from the system's type registry, not from the table.
    @Test(arguments: ["Photos.photoslibrary", "Tool.app", "x.FRAMEWORK", "Script.scptd", "Flow.workflow"])
    func packageNamesAreRecognized(name: String) {
        #expect(isPackage(name: name))
    }

    @Test func homeFolderNamedLikeAPackageIsNotOne() {
        #expect(isPackage(name: "jane.app"))
        #expect(isPackage(name: "jane.app", in: "/Users") == false)
        #expect(isInsidePackage("/Users/jane.app/Code") == false)
        #expect(isInsidePackage("/Users/jane/Photos.photoslibrary/originals/0"))
        #expect(isInsidePackage("/Users/jane/Photos.photoslibrary"))
    }

    @Test(arguments: ["Documents", ".app", "archive.zip", "noextension", "chart.js", "v1.2", "ends."])
    func ordinaryNamesAreNotPackages(name: String) {
        #expect(isPackage(name: name) == false)
    }

    @Test func eachFileIsVisitedWithItsLengthAndItsFolder() async throws {
        try fixture.file("a.bin", bytes: 5000)
        try fixture.file("sub/b.bin", bytes: 70_001)
        try FileManager.default.createSymbolicLink(atPath: fixture.path("link"), withDestinationPath: fixture.path("a.bin"))
        let visited = OSAllocatedUnfairLock(initialState: [String: Int64]())
        var rules = WalkRules()
        rules.file = { folder, entry in
            let path = folder + "/" + String(cString: entry.name)
            let length = entry.length
            visited.withLock { $0[path] = length }
        }

        _ = await walkRoot(rules: rules)

        #expect(visited.withLock { $0 } == [fixture.path("a.bin"): 5000, fixture.path("sub/b.bin"): 70_001])
    }

    @Test func fileAnotherDetectorReportedIsLeftOut() async throws {
        let kept = try fixture.file("a.bin", bytes: 5000)
        let reported = try fixture.file("b.bin", bytes: 90_000)
        var info = stat()
        try #require(lstat(reported, &info) == 0)
        var rules = WalkRules()
        rules.skipFiles = [info.st_ino]

        let tree = await walkRoot(rules: rules)

        #expect(tree.size == Fixture.allocated(kept))
        #expect(tree.complete == false, "a folder with a reported file inside is never reported whole")
    }
}
