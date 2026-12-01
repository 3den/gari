import Foundation
import Testing
@testable import HDJanitorCore

private struct StubDetector: Detector {
    let id = "stub"
    let title = "Stub"

    func scan(_ context: ScanContext) async {
        context.note("/unreadable", "Permission denied")
        context.note("/unreadable", "Permission denied")
        context.report(finding("/a", size: 1))
    }
}

struct DiskScannerTests {
    let fixture: Fixture

    init() throws {
        fixture = try Fixture()
    }

    @Test func scanStreamsEachDetectorsEventsAndSendsARepeatedNoteOnce() async throws {
        var events: [String] = []
        for await event in try fixture.scanner([StubDetector()]).scan(ScanOptions()) {
            switch event {
            case .started(let detector): events.append("started \(detector)")
            case .finding(let finding): events.append("finding \(finding.id)")
            case .note(let note): events.append("note \(note.location.path(percentEncoded: false))")
            case .progress: break
            case .finished(let detector): events.append("finished \(detector)")
            }
        }

        #expect(events == ["started stub", "note /unreadable", "finding stub:/a", "finished stub"])
    }

    @Test(.timeLimit(.minutes(1)))
    func detectorsAreCancelledWhenTheirConsumerStops() async throws {
        let detector = EndlessDetector()

        for await _ in try fixture.scanner([detector]).scan(ScanOptions()) { break }

        try await wait { detector.sawCancellation.withLock { $0 } }
    }

    @Test(arguments: [ScanScope.quick, .home])
    func nothingOnAnotherDiskIsScanned(scope: ScanScope) async throws {
        try fixture.file("cache/blob.bin")
        try fixture.file("Downloads/old/x.bin")
        try fixture.file("Apps/Old.app/Contents/x.bin")
        fixture.age(days: 300)
        let device = try #require(DiskScanner.device(of: fixture.root))
        let detectors: [any Detector] = [
            CacheDetector(locations: [CacheLocation("cache", "Cache")]),
            UnusedItemDetector(junkFolders: [JunkFolder("Downloads", "Download")], cacheLocations: [], appLastUsed: { _ in .distantPast }),
        ]
        let scanner = DiskScanner(detectors: detectors, home: fixture.url(""), applications: fixture.url("Apps"), startupDevice: device &+ 1)

        let result = try await scanner.run(.fixture(scope))

        #expect(result.findings.isEmpty)
        #expect(result.notes.isEmpty == false, "the owner sees why nothing is listed")
    }

    @Test func folderOnAnotherDeviceIsRejected() throws {
        let device = try #require(DiskScanner.device(of: fixture.root))
        let scanner = DiskScanner(detectors: [], home: fixture.url(""), startupDevice: device &+ 1)
        var options = ScanOptions()
        options.scope = .folders([fixture.url("")])

        #expect(throws: ScanRefusal.notOnStartupDisk(fixture.url(""))) { try scanner.validate(options) }
    }

    @Test func missingFolderIsRejected() throws {
        var options = ScanOptions()
        options.scope = .folders([fixture.url("missing")])

        #expect(throws: ScanRefusal.notAFolder(fixture.url("missing"))) { try fixture.scanner([]).validate(options) }
    }

    @Test func defaultOptionsAreTheDocumentedOnes() {
        let options = ScanOptions()

        #expect(options.scope == .quick)
        #expect(options.unusedAfterDays == 200)
        #expect(options.heavyItemMinimum == 100_000_000)
        #expect(options.cacheMinimum == 10_000_000)
    }

    @Test func rootInsideAnotherRootIsDropped() throws {
        let scope = ScanScope.folders([fixture.url("a"), fixture.url("a/b"), fixture.url("c"), fixture.url("a")])

        #expect(scope.roots(home: fixture.root) == [fixture.path("a"), fixture.path("c")])
    }

    @Test func homeScopeWalksTheHomeFolderAndCoversApplications() {
        #expect(ScanScope.home.roots(home: "/Users/me") == ["/Users/me"])
        #expect(ScanScope.home.contains("/Users/me/Library/Caches", home: "/Users/me"))
        #expect(ScanScope.home.contains("/Applications", home: "/Users/me"))
        #expect(ScanScope.home.contains("/Library/Caches", home: "/Users/me") == false)
    }

    @Test func quickScopeHasNoWalkRootsAndCoversEveryKnownLocation() {
        #expect(ScanScope.quick.roots(home: "/Users/me").isEmpty)
        #expect(ScanScope.quick.contains("/Library/Caches", home: "/Users/me"))
    }

    @Test func entireDiskStartsAtTheVolumeRoot() {
        #expect(ScanScope.entireDisk.roots(home: "/Users/me") == ["/"])
        #expect(ScanScope.entireDisk.contains("/Library/Caches", home: "/Users/me"))
    }

    @Test func findingsSortLargestFirst() {
        let findings = [finding("/small", size: 10), finding("/large", size: 300), finding("/b", size: 20), finding("/a", size: 20)]

        #expect(findings.largestFirst().map(\.id) == ["stub:/large", "stub:/a", "stub:/b", "stub:/small"])
    }

    @Test func groupedFindingIsLocatedAtTheFolderItsItemsShare() {
        let grouped = finding("/x/*", size: 1, items: ["/x/y/a", "/x/y/b", "/x/z/c"])

        #expect(grouped.location.path(percentEncoded: false) == "/x/")
        #expect(finding("/x/y/a", size: 1).location.path(percentEncoded: false) == "/x/y/a")
    }
}
