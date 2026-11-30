import Foundation
import Testing
@testable import HDJanitorCore

struct UnusedItemDetectorTests {
    let fixture: Fixture

    init() throws {
        fixture = try Fixture()
    }

    private func detector(junk: [JunkFolder] = [], caches: [CacheLocation] = [], protected: ProtectedLocations? = nil,
                          appLastUsed: @escaping @Sendable (URL) -> Date? = { _ in nil }) -> UnusedItemDetector {
        UnusedItemDetector(junkFolders: junk, cacheLocations: caches, protected: protected, appLastUsed: appLastUsed)
    }

    private func scan(_ options: ScanOptions = .fixture(.home), detectors: [any Detector]? = nil) async throws -> ScanResult {
        try await fixture.scanner(detectors ?? [detector()]).run(options)
    }

    @Test(arguments: [(300, 200, true), (100, 200, false), (100, 50, true)])
    func itemIsReportedOnlyPastTheUnusedAfterAge(age: Int, unusedAfterDays: Int, reported: Bool) async throws {
        try fixture.file("stuff/old/file.bin")
        fixture.age("stuff/old", days: age)
        try fixture.file("stuff/keep.txt")
        var options = ScanOptions.fixture(.home)
        options.unusedAfterDays = unusedAfterDays

        let result = try await scan(options)

        #expect(result.paths(under: fixture.root) == (reported ? ["stuff/old"] : []))
    }

    @Test func topmostWhollyUnusedFolderIsOneFinding() async throws {
        let a = try fixture.file("work/old/deep/a.bin", bytes: 40_000)
        let b = try fixture.file("work/old/b.bin", bytes: 9000)
        fixture.age("work/old", days: 300)
        try fixture.file("work/new.txt")

        let result = try await scan()

        let finding = try #require(result.findings.first)
        #expect(result.paths(under: fixture.root) == ["work/old"])
        #expect(finding.category == .unusedFolder)
        #expect(finding.risk == .review)
        #expect(finding.size == Fixture.allocated(a) + Fixture.allocated(b))
        #expect(finding.needsAdmin == false)
        #expect(finding.detector == "unused")
        let lastUsed = try #require(finding.lastUsed)
        #expect(abs(lastUsed.timeIntervalSinceNow + 300 * 86400) < 3600)
    }

    @Test func personalFolderIsNeverReportedAsAWhole() async throws {
        try fixture.file("Documents/archive/a.bin")
        try fixture.file("Documents/loose.bin")
        fixture.age("Documents", days: 300)

        let result = try await scan()

        #expect(result.paths(under: fixture.root) == ["Documents/*", "Documents/archive"])
    }

    @Test func looseUnusedFilesInAFolderStillInUseFormOneGroup() async throws {
        let old = try ["mix/a.bin", "mix/b.bin", "mix/c.bin"].map { try fixture.file($0, bytes: 20_000) }
        for name in ["mix/a.bin", "mix/b.bin", "mix/c.bin"] { fixture.age(name, days: 300) }
        try fixture.file("mix/fresh.bin")

        let result = try await scan()

        let finding = try #require(result.findings.first)
        #expect(result.findings.count == 1)
        #expect(finding.category == .unusedFile)
        #expect(Set(finding.items.map(\.url.lastPathComponent)) == ["a.bin", "b.bin", "c.bin"])
        #expect(finding.size == old.map(Fixture.allocated).reduce(0, +))
        #expect(finding.location.path(percentEncoded: false) == fixture.path("mix") + "/")
        #expect(finding.reason.contains("3 files"))
    }

    @Test func looseFilesBelowTheMinimumTogetherAreNotReported() async throws {
        let file = try fixture.file("mix/a.bin")
        try fixture.file("mix/b.bin")
        fixture.age("mix/a.bin", days: 300)
        fixture.age("mix/b.bin", days: 300)
        try fixture.file("mix/fresh.bin")
        var options = ScanOptions.fixture(.home)
        options.heavyItemMinimum = Fixture.allocated(file) * 2 + 1

        let result = try await scan(options)

        #expect(result.findings.isEmpty)
    }

    @Test func bytesTheCacheDetectorOwnsCountOnce() async throws {
        let cached = try fixture.file(".cache/tool/blob.bin", bytes: 30_000)
        let stored = try fixture.file("stuff/blob.bin", bytes: 50_000)
        fixture.age(days: 300)
        let caches = [CacheLocation(".cache/tool", "Tool cache")]

        let result = try await scan(detectors: [CacheDetector(locations: caches), detector(caches: caches)])

        #expect(result.paths(under: fixture.root) == [".cache/tool", "stuff"])
        #expect(result.findings.map(\.size).reduce(0, +) == Fixture.allocated(cached) + Fixture.allocated(stored))
    }

    @Test func findingsStayInsideTheChosenFoldersAndNestedRootsCountOnce() async throws {
        for side in ["a", "b"] {
            try fixture.file("\(side)/old/x.bin")
            fixture.age("\(side)/old", days: 300)
            try fixture.file("\(side)/keep.txt")
        }

        let result = try await scan(.fixture(.folders([fixture.url("a"), fixture.url("a/old")])))

        #expect(result.paths(under: fixture.root) == ["a/old"])
    }

    @Test func quickCoversOnlyTableLocationsAndHomeCoversThemToo() async throws {
        try fixture.file("Downloads/installer/x.bin")
        try fixture.file("other/y.bin")
        try fixture.file(".cache/tool/z.bin")
        fixture.age(days: 300)
        let caches = [CacheLocation(".cache/tool", "Tool cache")]
        let detectors: [any Detector] = [
            CacheDetector(locations: caches), detector(junk: [JunkFolder("Downloads", "Download")], caches: caches),
        ]

        let quick = try await scan(.fixture(.quick), detectors: detectors)
        let home = try await scan(.fixture(.home), detectors: detectors)

        #expect(quick.paths(under: fixture.root) == [".cache/tool", "Downloads/installer"])
        #expect(home.paths(under: fixture.root) == [".cache/tool", "Downloads/installer", "other"])
    }

    @Test func usualJunkFolderInsideTheLibraryIsCheckedAlthoughTheWalkSkipsTheLibrary() async throws {
        try fixture.file("Library/Backups/phone/x.bin")
        try fixture.file("Library/Other/y.bin")
        fixture.age(days: 300)

        let result = try await scan(detectors: [detector(junk: [JunkFolder("Library/Backups", "Device backup")])])

        #expect(result.paths(under: fixture.root) == ["Library/Backups/phone"])
        #expect(result.findings.first?.reason.hasPrefix("Device backup. ") == true)
    }

    @Test func unusedItemOutsideTheHomeFolderIsCaution() async throws {
        try fixture.folder("home")
        try fixture.file("outside/old/x.bin")
        fixture.age("outside/old", days: 300)
        try fixture.file("outside/keep.txt")
        let scanner = DiskScanner(detectors: [detector()], home: fixture.url("home"), applications: fixture.url("Apps"))

        let result = try await scanner.run(.fixture(.folders([fixture.url("outside")])))

        #expect(result.findings.map(\.risk) == [.caution])
    }

    @Test func itemInAFolderTheOwnerCannotWriteNeedsAdmin() async throws {
        try fixture.file("locked/old/x.bin")
        fixture.age("locked/old", days: 300)
        try fixture.file("locked/keep.txt")
        chmod(fixture.path("locked"), 0o555)

        let result = try await scan()

        #expect(result.paths(under: fixture.root) == ["locked/old"])
        #expect(result.findings.map(\.needsAdmin) == [true])
    }

    @Test func neverEnteredLocationIsSkippedAndItsParentIsNotReportedWhole() async throws {
        try fixture.file("stuff/system/x.bin")
        try fixture.file("stuff/y.bin")
        fixture.age(days: 300)
        let protected = ProtectedLocations(neverEntered: [fixture.path("stuff/system")])

        let result = try await scan(detectors: [detector(protected: protected)])

        #expect(result.paths(under: fixture.root) == ["stuff/*"])
        #expect(result.findings.flatMap(\.items).map(\.url.lastPathComponent) == ["y.bin"])
    }

    @Test func entriesUnderSystemIntegrityProtectionAreSkipped() async throws {
        var info = stat()
        try #require(lstat("/bin/ls", &info) == 0 && ProtectedLocations.isRestricted(info.st_flags))
        let scanner = DiskScanner(detectors: [detector(protected: ProtectedLocations())])
        var options = ScanOptions.fixture(.folders([URL(filePath: "/bin")]))
        options.unusedAfterDays = 1

        let result = try await scanner.run(options)

        #expect(result.findings.isEmpty)
    }

    @Test func whollyUnusedPackageIsOneItem() async throws {
        try fixture.file("stuff/Photos.photoslibrary/database/a.bin")
        try fixture.file("stuff/Photos.photoslibrary/b.bin")
        fixture.age("stuff/Photos.photoslibrary", days: 300)
        try fixture.file("stuff/fresh.txt")

        let result = try await scan()

        #expect(result.paths(under: fixture.root) == ["stuff/Photos.photoslibrary"])
        #expect(result.findings.map(\.category) == [.unusedFolder])
    }

    @Test func nothingInsideAPackageStillInUseIsReported() async throws {
        try fixture.file("stuff/Photos.photoslibrary/old.bin")
        fixture.age("stuff/Photos.photoslibrary/old.bin", days: 300)
        try fixture.file("stuff/Photos.photoslibrary/new.bin")

        let result = try await scan()

        #expect(result.findings.isEmpty)
    }

    @Test(arguments: [(300, true), (10, false), (nil, false)] as [(Int?, Bool)])
    func appIsReportedBySpotlightLastUsedDate(lastUsedDaysAgo: Int?, reported: Bool) async throws {
        try fixture.file("Apps/Old.app/Contents/MacOS/old", bytes: 40_000)
        fixture.age("Apps", days: 300)
        let lastUsed = lastUsedDaysAgo.map { Date.now.addingTimeInterval(-Double($0) * 86400) }

        let result = try await scan(.fixture(.quick), detectors: [detector(appLastUsed: { _ in lastUsed })])

        #expect(result.paths(under: fixture.root) == (reported ? ["Apps/Old.app"] : []))
        if reported {
            let finding = try #require(result.findings.first)
            #expect(finding.category == .unusedApp)
            #expect(finding.risk == .caution)
            #expect(finding.lastUsed == lastUsed)
        }
    }

    @Test func appInsideASubfolderOfApplicationsIsFoundInEveryScope() async throws {
        try fixture.file("Apps/Suite/Tool.app/Contents/MacOS/tool", bytes: 40_000)
        fixture.age("Apps", days: 300)
        let lastUsed = Date.now.addingTimeInterval(-300 * 86400)

        for scope in [ScanScope.quick, .home, .folders([fixture.url("Apps/Suite")])] {
            let result = try await scan(.fixture(scope), detectors: [detector(appLastUsed: { _ in lastUsed })])

            #expect(result.paths(under: fixture.root) == ["Apps/Suite/Tool.app"], "scope \(scope)")
        }
    }

    @Test func recentlyInstalledAppIsLeftAlone() async throws {
        try fixture.file("Apps/New.app/Contents/MacOS/new", bytes: 40_000)
        let lastUsed = Date.now.addingTimeInterval(-300 * 86400)

        let result = try await scan(.fixture(.quick), detectors: [detector(appLastUsed: { _ in lastUsed })])

        #expect(result.findings.isEmpty)
    }

    @Test func onlyAppsAreReportedInsideAnApplicationsFolder() async throws {
        try fixture.file("Apps/Suite/lib/Engine.framework/engine", bytes: 40_000)
        try fixture.file("Apps/Suite/readme.txt")
        try fixture.file("Apps/installer.dmg")
        fixture.age("Apps", days: 300)

        let result = try await scan(.fixture(.quick))

        #expect(result.findings.isEmpty)
    }

    @Test func unreadableFolderProducesANote() async throws {
        let locked = try fixture.folder("stuff/locked")
        try fixture.file("stuff/x.bin")
        fixture.age(days: 300)
        chmod(locked, 0)

        let result = try await scan()

        #expect(result.notes.map(\.location) == [URL(filePath: locked)])
        #expect(result.paths(under: fixture.root) == ["stuff/*"], "a folder that was not fully read is not reported whole")
    }

    @Test func scanChangesNothingOnDisk() async throws {
        try fixture.file("Downloads/installer/x.bin")
        try fixture.file(".cache/tool/z.bin")
        try fixture.file("stuff/y.bin")
        fixture.age(days: 300)
        let caches = [CacheLocation(".cache/tool", "Tool cache")]
        func listing() throws -> [String] {
            let paths = try #require(FileManager.default.enumerator(atPath: fixture.root)).compactMap { $0 as? String }
            return try paths.sorted().map { path in
                let attributes = try FileManager.default.attributesOfItem(atPath: fixture.path(path))
                return "\(path) \(attributes[.size] ?? "") \(attributes[.modificationDate] ?? "") \(attributes[.posixPermissions] ?? "")"
            }
        }
        let before = try listing()

        let result = try await scan(detectors: [CacheDetector(locations: caches), detector(caches: caches)])

        #expect(result.findings.count == 3)
        #expect(try listing() == before)
    }
}
