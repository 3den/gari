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

private func finding(_ path: String, size: Int64, items: [String]? = nil) -> Finding {
    let print = Fingerprint(device: 0, inode: 0, size: size, modified: 0)
    return Finding(id: "stub:" + path, category: .cache, items: (items ?? [path]).map { FindingItem(url: URL(filePath: $0), fingerprint: print) },
                   size: size, risk: .safe, reason: "", detector: "stub", needsAdmin: false)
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
    func scanEndsWhenItsConsumerStops() async throws {
        for index in 0..<200 { try fixture.file("d\(index)/f.bin", bytes: 10) }

        for await _ in try fixture.scanner([CacheDetector(), UnusedItemDetector(appLastUsed: { _ in nil })]).scan(.fixture(.home)) {
            break
        }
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

    @Test func homeScopeCoversTheHomeFolderAndApplications() {
        #expect(ScanScope.home.roots(home: "/Users/me") == ["/Users/me", "/Applications"])
        #expect(ScanScope.home.contains("/Users/me/Library/Caches", home: "/Users/me"))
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
