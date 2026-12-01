import Foundation
import Testing
@testable import HDJanitorCore

struct DuplicateDetectorTests {
    let fixture: Fixture

    init() throws {
        fixture = try Fixture()
    }

    private func options(_ scope: ScanScope = .home, minimum: Int64 = 1000) -> ScanOptions {
        var options = ScanOptions.fixture(scope)
        options.duplicateMinimum = minimum
        return options
    }

    private func scan(_ scope: ScanScope = .home, minimum: Int64 = 1000) async throws -> ScanResult {
        try await fixture.scanner([DuplicateDetector()]).run(options(scope, minimum: minimum))
    }

    private func relative(_ urls: [URL]) -> [String] {
        urls.map { String($0.path(percentEncoded: false).dropFirst(fixture.root.count + 1)) }.sorted()
    }

    /// Gives the file a creation date that many days ago.
    private func created(_ relative: String, days: Int) throws {
        try FileManager.default.setAttributes(
            [.creationDate: Date.now.addingTimeInterval(-Double(days) * 86400)], ofItemAtPath: fixture.path(relative))
    }

    @Test func copyIsAFindingAndTheKeptOneIsOnlyRelated() async throws {
        let first = try fixture.file("a/first.bin", bytes: 300_000)
        let copy = try fixture.file("b/copy.bin", bytes: 300_000)
        try created("a/first.bin", days: 10)
        try created("b/copy.bin", days: 5)

        let result = try await scan()

        let finding = try #require(result.findings.first)
        #expect(result.findings.count == 1)
        #expect(finding.id == "duplicate:" + first)
        #expect(finding.category == .duplicate)
        #expect(finding.risk == .review)
        #expect(finding.detector == "duplicates")
        #expect(finding.items.map(\.path) == [copy])
        #expect(finding.related.map { $0.path(percentEncoded: false) } == [first])
        #expect(finding.size == Fixture.allocated(copy))
        #expect(finding.reason == "Same content as ~/a/first.bin")
        #expect(finding.needsAdmin == false)
        #expect(await measure(copy, rules: WalkRules())?.fingerprint == finding.items.first?.fingerprint)
    }

    @Test func threeCopiesAreOneFindingWithTwoItems() async throws {
        for (index, name) in ["one.bin", "two.bin", "three.bin"].enumerated() {
            try fixture.file(name)
            try created(name, days: 10 - index)
        }

        let finding = try #require(try await scan().findings.first)

        #expect(relative(finding.items.map(\.url)) == ["three.bin", "two.bin"])
        #expect(relative(finding.related) == ["one.bin"])
        #expect(finding.size == 2 * Fixture.allocated(fixture.path("one.bin")))
    }

    @Test(arguments: [0, 150_000, 299_999])
    func filesOfEqualSizeAndDifferentContentAreNotDuplicates(offset: Int) async throws {
        let path = try fixture.file("a.bin", bytes: 300_000)
        var changed = try Data(contentsOf: URL(filePath: path))
        changed[offset] = 0
        try changed.write(to: fixture.url("b.bin"))

        #expect(try await scan().findings.isEmpty)
    }

    @Test func twoSetsOfTheSameSizeAreTwoFindings() async throws {
        for name in ["x1.bin", "x2.bin"] { try Data(repeating: 1, count: 5000).write(to: fixture.url(name)) }
        for name in ["y1.bin", "y2.bin"] { try Data(repeating: 2, count: 5000).write(to: fixture.url(name)) }

        let sets = try await scan().findings.map { relative($0.items.map(\.url) + $0.related) }

        #expect(Set(sets) == [["x1.bin", "x2.bin"], ["y1.bin", "y2.bin"]])
    }

    @Test func fileBelowTheMinimumIsNotConsidered() async throws {
        try fixture.file("a.bin", bytes: 999)
        try fixture.file("b.bin", bytes: 999)

        #expect(try await scan().findings.isEmpty)
        #expect(try await scan(minimum: 999).findings.count == 1)
    }

    // MARK: The kept copy

    @Test func copyOutsideDownloadsIsKeptEvenWhenItIsNewer() async throws {
        try fixture.file("Downloads/movie.mov")
        try fixture.file("Movies/some/long/way/down/movie.mov")
        try created("Downloads/movie.mov", days: 100)
        try created("Movies/some/long/way/down/movie.mov", days: 1)

        let finding = try #require(try await scan().findings.first)

        #expect(relative(finding.related) == ["Movies/some/long/way/down/movie.mov"])
    }

    @Test func earliestCreatedIsKeptBeforeTheShortestPath() async throws {
        try fixture.file("short.bin")
        try fixture.file("a/much/longer/path.bin")
        try created("short.bin", days: 1)
        try created("a/much/longer/path.bin", days: 100)

        let finding = try #require(try await scan().findings.first)

        #expect(relative(finding.related) == ["a/much/longer/path.bin"])
    }

    @Test func shortestPathIsKeptWhenCreatedTogether() async throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        for name in ["a/longer.bin", "b.bin"] {
            try fixture.file(name)
            try FileManager.default.setAttributes([.creationDate: date], ofItemAtPath: fixture.path(name))
        }

        let finding = try #require(try await scan().findings.first)

        #expect(relative(finding.related) == ["b.bin"])
    }

    // MARK: Hard links

    @Test func hardLinksAreNotDuplicates() async throws {
        let file = try fixture.file("a.bin")
        try FileManager.default.linkItem(atPath: file, toPath: fixture.path("b.bin"))

        #expect(try await scan().findings.isEmpty)
    }

    @Test func linkedCopyIsOfferedUnderAllItsNamesAndCountsOnce() async throws {
        try fixture.file("kept.bin")
        try created("kept.bin", days: 10)
        let copy = try fixture.file("copy.bin")
        try FileManager.default.linkItem(atPath: copy, toPath: fixture.path("link.bin"))

        let finding = try #require(try await scan().findings.first)

        #expect(relative(finding.items.map(\.url)) == ["copy.bin", "link.bin"])
        #expect(finding.size == Fixture.allocated(copy))
    }

    @Test func linkedCopyWithANameOutOfReachIsNotOffered() async throws {
        try fixture.file("kept.bin")
        try created("kept.bin", days: 10)
        let copy = try fixture.file("copy.bin")
        try fixture.folder("node_modules")
        try FileManager.default.linkItem(atPath: copy, toPath: fixture.path("node_modules/link.bin"))

        #expect(try await scan().findings.isEmpty)
    }

    // MARK: What is left out

    @Test(arguments: ["Library/Application Support/x", ".hidden", "project/node_modules", "project/build", "Photos.photoslibrary", "Apps/A.app/Contents", ".Trash"])
    func fileInASkippedFolderIsNotACopy(folder: String) async throws {
        try fixture.file("kept.bin")
        try fixture.file(folder + "/copy.bin")

        #expect(try await scan().findings.isEmpty)
    }

    @Test func looseFileInAnApplicationsFolderIsACopy() async throws {
        try fixture.file("Documents/kept.bin")
        try created("Documents/kept.bin", days: 10)
        try fixture.file("Applications/installer.bin")

        #expect(try await scan().findings.map { relative($0.items.map(\.url)) } == [["Applications/installer.bin"]])
    }

    @Test func neverEnteredLocationAndLinkAreNotFollowed() async throws {
        try fixture.file("kept.bin")
        try fixture.file("closed/copy.bin")
        try FileManager.default.createSymbolicLink(atPath: fixture.path("link.bin"), withDestinationPath: fixture.path("kept.bin"))
        let detector = DuplicateDetector(protected: ProtectedLocations(neverEntered: [fixture.path("closed")]))

        #expect(try await fixture.scanner([detector]).run(options()).findings.isEmpty)
    }

    @Test func placeholderIsNeverACandidate() {
        "name".withCString { name in
            var entry = DirectoryEntry(name: name)
            entry.kind = .file
            entry.length = 5_000_000
            #expect(DuplicateDetector.isCandidate(entry, minimum: 1_000_000))

            entry.flags = UInt32(SF_DATALESS)
            #expect(DuplicateDetector.isCandidate(entry, minimum: 1_000_000) == false)
        }
    }

    @Test func quickScanReportsNothing() async throws {
        try fixture.file("Downloads/a.bin")
        try fixture.file("Downloads/b.bin")

        #expect(try await scan(.quick).findings.isEmpty)
    }

    @Test func chosenHiddenFolderIsWalkedAndChosenLibraryFolderIsNot() async throws {
        for folder in [".dotfiles", "Library/Data"] {
            try fixture.file(folder + "/a.bin")
            try fixture.file(folder + "/b.bin")
        }

        #expect(try await scan(.folders([fixture.url(".dotfiles")])).findings.count == 1)
        #expect(try await scan(.folders([fixture.url("Library/Data")])).findings.isEmpty)
    }

    @Test func chosenPackageIsLeftOutWithANote() async throws {
        try fixture.file("A.photoslibrary/a.bin")
        try fixture.file("A.photoslibrary/b.bin")

        let result = try await scan(.folders([fixture.url("A.photoslibrary")]))

        #expect(result.findings.isEmpty)
        #expect(result.notes.count == 1)
    }

    @Test func copyOutsideTheHomeFolderIsCaution() async throws {
        let outside = try Fixture()
        try outside.file("a.bin")
        try outside.file("b.bin")

        let result = try await scan(.folders([outside.url("")]))

        #expect(result.findings.map(\.risk) == [.caution])
    }

    @Test func copyInsideAnUnusedFindingIsInNoSet() async throws {
        try fixture.file("work/kept.bin")
        try fixture.file("old/archive/copy.bin")
        fixture.age("old/archive", days: 300)
        let unused = UnusedItemDetector(junkFolders: [], cacheLocations: [], appLastUsed: { _ in nil })

        let result = try await fixture.scanner([DuplicateDetector(), unused]).run(options())

        #expect(result.findings.map(\.category) == [.unusedFolder])
    }

    @Test func fileThatCannotBeReadIsNoted() async throws {
        try fixture.file("a.bin")
        chmod(try fixture.file("b.bin"), 0)

        let result = try await scan()

        #expect(result.findings.isEmpty)
        #expect(result.notes.map { $0.location.path(percentEncoded: false) } == [fixture.path("b.bin")])
    }

    @Test func hashingChangesNeitherTime() async throws {
        let paths = try ["a.bin", "b.bin"].map { try fixture.file($0, bytes: 300_000) }
        let seconds = Int(Date.now.timeIntervalSince1970) - 100 * 86400
        for path in paths { lutimes(path, [timeval(tv_sec: seconds, tv_usec: 0), timeval(tv_sec: seconds + 10, tv_usec: 0)]) }

        #expect(try await scan().findings.count == 1)

        for path in paths {
            var info = stat()
            try #require(lstat(path, &info) == 0)
            #expect(info.st_atimespec.tv_sec == seconds)
            #expect(info.st_mtimespec.tv_sec == seconds + 10)
        }
    }
}
