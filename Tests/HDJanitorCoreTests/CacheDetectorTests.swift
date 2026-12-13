import Foundation
import Testing
@testable import HDJanitorCore

struct CacheDetectorTests {
    let fixture: Fixture

    init() throws {
        fixture = try Fixture()
    }

    private func scan(_ locations: [CacheLocation], scope: ScanScope = .quick, minimum: Int64 = 1) async throws -> ScanResult {
        var options = ScanOptions.fixture(scope)
        options.cacheMinimum = minimum
        return try await fixture.scanner([CacheDetector(locations: locations)]).run(options)
    }

    @Test func tableLocationIsReportedWhateverItsAge() async throws {
        let blob = try fixture.file(".tool/cache/blob.bin", bytes: 30_000)

        let result = try await scan([CacheLocation(".tool/cache", "Tool cache")])

        let finding = try #require(result.findings.first)
        #expect(result.findings.count == 1)
        #expect(finding.category == .cache)
        #expect(finding.risk == .safe)
        #expect(finding.reason == "Tool cache")
        #expect(finding.detector == "caches")
        #expect(finding.size == Fixture.allocated(blob))
        #expect(finding.items.map(\.url) == [fixture.url(".tool/cache")])
        #expect(finding.items.first?.fingerprint.size == finding.size)
        #expect(finding.needsAdmin == false)
    }

    @Test func cacheBelowTheMinimumIsNotReported() async throws {
        let blob = try fixture.file(".tool/cache/blob.bin")

        let result = try await scan([CacheLocation(".tool/cache", "Tool cache")], minimum: Fixture.allocated(blob) + 1)

        #expect(result.findings.isEmpty)
    }

    @Test func eachEntryOfAnApplicationCacheFolderIsItsOwnFinding() async throws {
        try fixture.file("Library/Caches/com.example.one/data.bin")
        try fixture.file("Library/Caches/com.example.two/data.bin")
        try fixture.file("Library/Caches/.hidden/data.bin")
        try fixture.file("Library/Caches/loose.db")

        let result = try await scan([CacheLocation("Library/Caches", "Application cache", eachEntry: true)])

        #expect(result.paths(under: fixture.root)
            == ["Library/Caches/com.example.one", "Library/Caches/com.example.two", "Library/Caches/loose.db"])
    }

    @Test func cacheInsideAGitWorktreeNeedsReview() async throws {
        try fixture.folder("project/.git")
        try fixture.file("project/.cache/blob.bin")

        let result = try await scan([CacheLocation("project/.cache", "Build cache")])

        #expect(result.findings.map(\.risk) == [.review])
    }

    /// A cache that leaves another row's bytes out never measures the same again, so it could not be moved to the Trash.
    @Test func noStandardLocationLiesInsideAnotherCache() {
        let rows = CacheLocation.standard().map { (path: $0.resolved(home: "/home"), eachEntry: $0.eachEntry) }
        for row in rows where !row.eachEntry {
            let holders = rows.filter { $0.path != row.path && isInside(row.path, $0.path) }
            #expect(holders.allSatisfy { $0.eachEntry && $0.path == split(row.path).parent }, "\(row.path)")
        }
    }

    @Test func bytesOfALocationInsideAnotherCountOnce() async throws {
        let outer = try fixture.file("Library/Caches/Brew/api.json", bytes: 9000)
        let inner = try fixture.file("Library/Caches/Brew/downloads/bottle.tar", bytes: 60_000)

        let result = try await scan([
            CacheLocation("Library/Caches/Brew/downloads", "Downloads"),
            CacheLocation("Library/Caches", "Application cache", eachEntry: true),
        ])

        let sizes = Dictionary(uniqueKeysWithValues: zip(result.paths(under: fixture.root), result.findings.largestFirst().reversed().map(\.size)))
        #expect(sizes == ["Library/Caches/Brew": Fixture.allocated(outer), "Library/Caches/Brew/downloads": Fixture.allocated(inner)])
    }

    @Test func locationOutsideTheScopeIsNotScanned() async throws {
        try fixture.file("inside/cache/blob.bin")
        try fixture.file("outside/cache/blob.bin")

        let result = try await scan(
            [CacheLocation("inside/cache", "Inside"), CacheLocation("outside/cache", "Outside")],
            scope: .folders([fixture.url("inside")]))

        #expect(result.paths(under: fixture.root) == ["inside/cache"])
    }

    @Test func cacheInAFolderTheOwnerCannotWriteNeedsAdmin() async throws {
        try fixture.file("system/cache/blob.bin")
        chmod(fixture.path("system"), 0o555)

        let result = try await scan([CacheLocation("system/cache", "System cache")])

        #expect(result.findings.map(\.needsAdmin) == [true])
    }

    @Test(arguments: [
        CacheLocation(".tool/cache", "Tool cache"),
        CacheLocation(".tool/cache", "Tool caches", eachEntry: true),
        CacheLocation(".tool", "Tool caches", eachEntry: true),
    ])
    func locationBehindALinkIsNotScanned(location: CacheLocation) async throws {
        let elsewhere = try Fixture()
        try elsewhere.file("cache/blob.bin")
        try FileManager.default.createSymbolicLink(atPath: fixture.path(".tool"), withDestinationPath: elsewhere.root)

        let result = try await scan([location])

        #expect(result.findings.isEmpty)
        #expect(result.notes.isEmpty)
    }

    @Test func locationUnderSystemIntegrityProtectionIsNotScanned() async throws {
        var info = stat()
        try #require(lstat("/bin", &info) == 0 && ProtectedLocations.isRestricted(info.st_flags))

        let result = try await scan([CacheLocation("/bin", "System folder")], minimum: 0)

        #expect(result.findings.isEmpty)
    }

    @Test func pickedEntryOfACacheFolderIsACache() async throws {
        let blob = try fixture.file("Library/Caches/com.example.one/data.bin")
        try fixture.file("Library/Caches/com.example.two/data.bin")

        let result = try await scan(
            [CacheLocation("Library/Caches", "Application cache", eachEntry: true)],
            scope: .folders([fixture.url("Library/Caches/com.example.one")]))

        #expect(result.paths(under: fixture.root) == ["Library/Caches/com.example.one"])
        #expect(result.findings.map(\.size) == [Fixture.allocated(blob)])
    }

    @Test func cacheFolderWhoseEntriesCannotBeReadIsNoted() async throws {
        try fixture.file("Library/Caches/com.example.one/data.bin")
        // Without search permission the names can be listed, but not the entries behind them.
        chmod(fixture.path("Library/Caches"), 0o444)

        let result = try await scan([CacheLocation("Library/Caches", "Application cache", eachEntry: true)])

        #expect(result.findings.isEmpty)
        #expect(result.notes.isEmpty == false)
    }

    @Test func entryThatIsALeftoverIsNotACache() async throws {
        try fixture.app("Apps/Installed.app", id: "com.example.Installed")
        try fixture.file("Library/Caches/com.example.Gone/data.bin")
        fixture.age("Library", days: 300)
        try fixture.file("Library/Caches/com.example.InUse/data.bin")
        try fixture.file("Library/Caches/com.example.Installed/data.bin")
        let caches = CacheDetector(locations: [CacheLocation("Library/Caches", "Application cache", eachEntry: true)])
        let leftovers = LeftoverDetector(spotlightIDs: { [] })

        let result = try await fixture.scanner([caches, leftovers]).run(.fixture(.home))

        #expect(result.findings.map(\.id).sorted() == [
            "cache:" + fixture.path("Library/Caches/com.example.InUse"),
            "cache:" + fixture.path("Library/Caches/com.example.Installed"),
            "leftover:com.example.gone",
        ])
    }
}
