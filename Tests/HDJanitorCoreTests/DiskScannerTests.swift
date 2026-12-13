import Foundation
import os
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

/// Reports how many items the detectors it waits for have reported.
private struct WaitingDetector: Detector {
    let id = "waiting"
    let title = "Waiting"
    let others: [String]
    let waited = OSAllocatedUnfairLock(initialState: false)

    func scan(_ context: ScanContext) async {
        let items = await context.items(reportedBy: others)
        waited.withLock { $0 = true }
        context.report(finding("/waited", size: Int64(items.count)))
    }
}

/// Lets the detectors that wait for it start waiting before it reports.
private struct SlowDetector: Detector {
    let id = "slow"
    let title = "Slow"

    func scan(_ context: ScanContext) async {
        try? await Task.sleep(for: .milliseconds(50))
        context.report(finding("/a/*", size: 1, items: ["/a/x", "/a/y"]))
        context.report(finding("/b", size: 1))
    }
}

/// Reports what it is given.
private struct FixedDetector: Detector {
    let id = "fixed"
    let title = "Fixed"
    let findings: [Finding]

    func scan(_ context: ScanContext) async {
        for finding in findings { context.report(finding) }
    }
}

struct DiskScannerTests {
    let fixture: Fixture

    init() throws {
        fixture = try Fixture()
    }

    private func stub(_ relative: String..., category: FindingCategory = .cache) -> Finding {
        var stub = finding(fixture.path(relative[0]), size: 1, items: relative.map(fixture.path))
        stub.category = category
        return stub
    }

    private func scan(_ findings: [Finding], open: OpenFiles?, waiting: WaitingDetector? = nil) async throws -> ScanResult {
        let detectors: [any Detector] = [FixedDetector(findings: findings)] + (waiting.map { [$0] } ?? [])
        return try await DiskScanner(detectors: detectors, home: fixture.url(""), applications: fixture.url("Apps"), openFiles: { open })
            .run(ScanOptions())
    }

    @Test func findingInUseIsNotListedUnlessItIsPossibleMalware() async throws {
        let open = OpenFiles(paths: [fixture.path("busy/blob.bin"), fixture.path("Apps/Running.app/Contents/MacOS/Running")])
        let findings = [
            stub("busy"), stub("idle"), stub("Apps/Running.app", category: .unusedApp), stub("busy/blob.bin", category: .malware),
        ]
        let waiting = WaitingDetector(others: ["fixed"])

        let result = try await scan(findings, open: open, waiting: waiting)

        #expect(Set(result.findings.map(\.id)) == ["stub:" + fixture.path("busy/blob.bin"), "stub:" + fixture.path("idle"), "stub:/waited"])
        // What is in use still belongs to the detector that found it, so no other one lists it.
        #expect(result.findings.first { $0.id == "stub:/waited" }?.size == 4)
        #expect(result.notes.isEmpty)
    }

    @Test func onlyTheFilesInUseLeaveAGroupButALeftoverLeavesWhole() async throws {
        let open = OpenFiles(paths: [fixture.path("Downloads/b.bin"), fixture.path("Library/Caches/com.example.gone/db")])
        let findings = [
            stub("Downloads/a.bin", "Downloads/b.bin", "Downloads/c.bin", category: .unusedFile),
            stub("Library/Preferences/com.example.gone.plist", "Library/Caches/com.example.gone", category: .leftover),
        ]

        let result = try await scan(findings, open: open)

        #expect(result.findings.map { $0.items.map(\.url.lastPathComponent) } == [["a.bin", "c.bin"]])
    }

    @Test func unusedAppLeavesWholeWhenItOrItsLaunchItemIsInUseAndOtherwiseLosesOnlyTheDataInUse() async throws {
        let open = OpenFiles(paths: [
            fixture.path("Apps/Running.app/Contents/MacOS/Running"), fixture.path("Library/LaunchAgents/com.example.b.plist"),
            fixture.path("Library/Caches/com.example.c/db"),
        ])
        let findings = [
            stub("Apps/Running.app", "Library/Caches/com.example.a", category: .unusedApp),
            stub("Apps/B.app", "Library/LaunchAgents/com.example.b.plist", category: .unusedApp),
            stub("Apps/C.app", "Library/Caches/com.example.c", "Library/Preferences/com.example.c.plist", category: .unusedApp),
        ]

        let result = try await scan(findings, open: open)

        #expect(result.findings.map { $0.items.map(\.url.lastPathComponent) } == [["C.app", "com.example.c.plist"]])
        #expect(result.findings.map(\.category) == [.unusedApp], "what an app in use leaves is not listed as a leftover")
    }

    @Test func whatALaunchItemNamesIsNotListed() async throws {
        try fixture.plist("Library/LaunchAgents/com.example.agent.plist",
                          ["Program": fixture.path("tools/bin/helper"), "ProgramArguments": ["helper", fixture.path("data")]])

        let result = try await scan([stub("tools"), stub("data"), stub("other")], open: OpenFiles())

        #expect(result.paths(under: fixture.root) == ["other"])
    }

    @Test func unreadableListOfOpenFilesListsEverythingAndSaysSo() async throws {
        try fixture.plist("Library/LaunchAgents/com.example.agent.plist", ["Program": fixture.path("tools/bin/helper")])

        let result = try await scan([stub("tools"), stub("other")], open: nil)

        #expect(result.paths(under: fixture.root) == ["other", "tools"])
        #expect(result.notes.map(\.reason) == ["Could not list the open files, so items in use are listed too"])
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
            UnusedItemDetector(junkFolders: [JunkFolder("Downloads", "Download")], cacheLocations: []),
            UnusedAppDetector(dataFolders: [], launchFolders: [], appLastUsed: { _ in .distantPast }, spotlightIDs: { [] }),
        ]
        let scanner = DiskScanner(detectors: detectors, home: fixture.url(""), applications: fixture.url("Apps"), startupDevice: device &+ 1,
                                  openFiles: { OpenFiles() })

        let result = try await scanner.run(.fixture(scope))

        #expect(result.findings.isEmpty)
        #expect(result.notes.isEmpty == false, "the owner sees why nothing is listed")
    }

    @Test func folderOnAnotherDeviceIsRejected() throws {
        let device = try #require(DiskScanner.device(of: fixture.root))
        let scanner = DiskScanner(detectors: [], home: fixture.url(""), startupDevice: device &+ 1, openFiles: { OpenFiles() })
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
        #expect(options.duplicateMinimum == 1_000_000)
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

    @Test(.timeLimit(.minutes(1)))
    func detectorWaitsForAnotherAndSeesWhatItReported() async throws {
        let result = try await fixture.scanner([WaitingDetector(others: ["slow"]), SlowDetector()]).run(ScanOptions())

        #expect(result.findings.first { $0.id == "stub:/waited" }?.size == 3)
    }

    @Test(.timeLimit(.minutes(1)))
    func detectorDoesNotWaitForOneThatIsNotPartOfTheScan() async throws {
        let result = try await fixture.scanner([WaitingDetector(others: ["absent"])]).run(ScanOptions())

        #expect(result.findings.map(\.size) == [0])
    }

    @Test(.timeLimit(.minutes(1)))
    func cancellingTheScanEndsTheWait() async throws {
        let waiting = WaitingDetector(others: ["endless"])
        let start = ContinuousClock.now

        for await event in try fixture.scanner([waiting, EndlessDetector()]).scan(ScanOptions()) {
            if case .finding = event { break }
        }

        try await wait { waiting.waited.withLock { $0 } }
        #expect(ContinuousClock.now - start < .seconds(9), "the endless detector runs ten seconds unless it is cancelled")
    }

    @Test func defaultDetectorsAreTheSixOfTheApp() {
        #expect(DiskScanner().detectors.map(\.id) == ["caches", "unused", "apps", "leftovers", "duplicates", "malware"])
    }

    /// Every detector at once, over a home where each could claim the files of another.
    @Test func noItemIsListedTwiceWhenEveryDetectorRuns() async throws {
        try fixture.app("Apps/Installed.app", id: "com.example.Installed")
        try fixture.file("Library/Caches/com.example.Gone/blob.bin")
        try fixture.file("Library/Caches/com.example.Installed/blob.bin")
        try fixture.file("Downloads/old/blob.bin")
        try fixture.file("Documents/blob.bin")
        fixture.age(days: 300)
        try fixture.file("Documents/copy.bin")
        try fixture.file("Documents/second copy.bin")
        var options = ScanOptions.fixture(.home)
        options.duplicateMinimum = 1
        let caches = [CacheLocation("Library/Caches", "Application cache", eachEntry: true)]
        let detectors: [any Detector] = [
            CacheDetector(locations: caches), UnusedItemDetector(junkFolders: [], cacheLocations: caches),
            UnusedAppDetector(appLastUsed: { _ in nil }, spotlightIDs: { [] }),
            LeftoverDetector(spotlightIDs: { [] }), DuplicateDetector(), MalwareDetector(cacheLocations: caches),
        ]

        let result = try await fixture.scanner(detectors).run(options)

        let found = Dictionary(grouping: result.findings, by: \.category)
            .mapValues { $0.flatMap(\.items).map { String($0.path.dropFirst(fixture.root.count + 1)) }.sorted() }
        #expect(found[.leftover] == ["Library/Caches/com.example.Gone"])
        #expect(found[.cache] == ["Library/Caches/com.example.Installed"])
        #expect(found[.unusedFile] == ["Documents/blob.bin"])
        #expect(found[.unusedFolder] == ["Downloads/old"])
        #expect(found[.duplicate]?.count == 1)
        #expect(result.findings.filter { $0.category == .duplicate }.flatMap(\.related).allSatisfy { $0.lastPathComponent.hasSuffix("copy.bin") })
        #expect(found.keys.count == 5)
    }
}
