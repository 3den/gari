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

    // MARK: Admin mode

    @Test func scanInAdminModeReadsUnreadableLocations() async throws {
        try fixture.file("x/RootOnly/old.bin")
        try fixture.file("x/Never/old.bin")
        try fixture.file("x/Guarded/old.bin")
        try fixture.file("x/Users/alex/Documents/old.bin")
        fixture.age("x", days: 400)
        for name in ["RootOnly", "Never", "Guarded"] { chmod(fixture.path("x/" + name), 0) }
        var protected = ProtectedLocations.standard(home: fixture.root)
        protected.neverEntered.insert(fixture.path("x/Never"))
        protected.enteredOnlyFor[fixture.path("x/Users")] = ["me"]
        protected.homesFolder = fixture.path("x/Users")
        let scanner = fixture.scanner([UnusedItemDetector(junkFolders: [], cacheLocations: [], protected: protected)])
        let options = ScanOptions.fixture(.folders([fixture.url("x")]))
        let helper = FakeHelper(home: fixture.root, protected: protected, locked: [fixture.path("x/RootOnly")],
                                guarded: [fixture.path("x/Guarded")])

        let standard = try await scanner.run(options)
        let admin = try await scanner.run(options, helper: helper)

        #expect(standard.findings.isEmpty)
        #expect(Set(standard.notes.map { [$0.location.path(percentEncoded: false), $0.reason] }) == [
            [fixture.path("x/RootOnly"), "Permission denied"], [fixture.path("x/Guarded"), "Permission denied"],
            [fixture.path("x/Users/alex"), "Another user's home folder"],
        ])
        #expect(admin.paths(under: fixture.root) == ["x/RootOnly"])
        #expect(admin.findings.map(\.needsAdmin) == [true])
        #expect(admin.notes.map(\.location) == [fixture.url("x/Guarded")], "what the helper read is no note, and another home is read under R6")
        #expect(admin.notes.first?.reason.contains("Full Disk Access") == true)
        #expect(helper.requests.contains { if case .walk(let path, _, _) = $0 { path.hasPrefix(fixture.path("x/Never")) } else { false } } == false,
                "a never-entered location is not entered as administrator either")

        // A disk mounted elsewhere stays out, with the same note.
        try fixture.file("Downloads/old/x.bin")
        fixture.age("Downloads", days: 400)
        let device = try #require(DiskScanner.device(of: fixture.root))
        let elsewhere = DiskScanner(detectors: [UnusedItemDetector(junkFolders: [JunkFolder("Downloads", "Download")], cacheLocations: [])],
                                    home: fixture.url(""), applications: fixture.url("Apps"), startupDevice: device &+ 1,
                                    openFiles: { OpenFiles() })
        let mounted = try await elsewhere.run(.fixture(.home), helper: helper)
        #expect(mounted.findings.isEmpty)
        #expect(mounted.notes.contains { $0.reason == "On another disk" })
    }

    @Test func otherUsersHomeListsJunkButNoPersonalFile() async throws {
        let users = fixture.path("Users")
        let me = try fixture.folder("Users/me")
        try fixture.file("Users/me/Movies/trip.mov", bytes: 20_000)
        let alex = users + "/alex"
        let junk = ["Library/Caches/com.spotify.client", "Library/Logs/DiagnosticReports", ".npm/_cacache"]
        for folder in junk { try fixture.file("Users/alex/" + folder + "/data.bin", bytes: 30_000) }
        for file in [
            "Documents/old-report.pdf", "Pictures/Photos Library.photoslibrary/database.db", "Music/Music/library.musicdb",
            "Library/Application Support/MobileSync/Backup/0000-0001/Manifest.db", "Downloads/installer.dmg",
            "Library/Application Support/com.example.gone/data.bin",
        ] { try fixture.file("Users/alex/" + file, bytes: 50_000) }
        try fixture.file("Users/alex/Movies/trip.mov", bytes: 20_000)
        fixture.age("Users", days: 400)
        chmod(alex, 0)
        var protected = ProtectedLocations.standard(home: me)
        protected.enteredOnlyFor[users] = ["me", "Shared"]
        protected.homesFolder = users
        let detectors: [any Detector] = [
            CacheDetector(protected: protected), UnusedItemDetector(protected: protected),
            UnusedAppDetector(protected: protected, appLastUsed: { _ in .distantPast }, spotlightIDs: { ["com.example.installed"] }),
            LeftoverDetector(spotlightIDs: { ["com.example.installed"] }), DuplicateDetector(protected: protected), MalwareDetector(),
        ]
        let scanner = DiskScanner(detectors: detectors, home: URL(filePath: me), applications: fixture.url("Apps"), openFiles: { OpenFiles() })
        let helper = FakeHelper(home: me, protected: protected, locked: [alex])

        let result = try await scanner.run(.fixture(.folders([URL(filePath: users)])), helper: helper)

        let listed = result.findings.filter { $0.items.contains { isInside($0.path, alex) } }
        #expect(Set(listed.map(\.id)) == Set(junk.map { "cache:" + alex + "/" + $0 }))
        #expect(listed.allSatisfy { $0.category == .cache && $0.needsAdmin })
        #expect(result.notes.filter { isInside($0.location.path(percentEncoded: false), alex) }.isEmpty)
    }

    @Test func folderTheOwnerCannotWriteNeedsAdmin() async throws {
        let rootOwned = try fixture.folder("ro/RootOwned")
        chmod(rootOwned, 0o555)
        chmod(fixture.path("ro"), 0o555)
        let rootApp = try fixture.folder("Applications/Root.app")
        chmod(rootApp, 0o555)
        let mineApp = try fixture.folder("Applications/Mine.app")
        let rootLog = try fixture.file("Library/Caches/root.log")
        chmod(rootLog, 0o444)
        // A sticky folder of root's that macOS makes, with a file of another account's in it.
        let report = "/Users/Shared/.localized"
        var info = stat()
        try #require(lstat(report, &info) == 0 && info.st_uid != getuid())
        try #require(lstat("/Users/Shared", &info) == 0 && info.st_mode & S_ISVTX != 0 && info.st_uid != getuid())
        let mine = "/private/tmp/hdjanitor-\(UUID().uuidString).log"
        try Data("x".utf8).write(to: URL(filePath: mine))
        defer { try? FileManager.default.removeItem(atPath: mine) }
        let findings = [rootOwned, rootApp, mineApp, report, mine, rootLog].map { finding($0, size: 1) }

        let result = try await fixture.scanner([NeedsAdminProbe(findings: findings)]).run(ScanOptions())

        let needsAdmin = Dictionary(uniqueKeysWithValues: result.findings.map { ($0.items[0].path, $0.needsAdmin) })
        #expect(needsAdmin == [rootOwned: true, rootApp: true, mineApp: false, report: true, mine: false, rootLog: false])
    }
}

/// Reports what it is given, marked as the scan judges what needs administrator rights.
private struct NeedsAdminProbe: Detector {
    let id = "probe"
    let title = "Probe"
    let findings: [Finding]

    func scan(_ context: ScanContext) async {
        for var finding in findings {
            finding.needsAdmin = context.needsAdmin(finding.items[0].path)
            context.report(finding)
        }
    }
}

extension DiskScannerTests {
    @Test(arguments: [true, false])
    func runningOrphanIsListedOnlyAsPossibleMalware(suspicious: Bool) async throws {
        let tree = try Fixture(in: Fixture.buildFolder)
        let program = suspicious ? try fixture.file("gone/agent") : try tree.file("Library/Application Support/com.example.gone/agent")
        let path = try tree.plist("Library/LaunchAgents/com.example.gone.wake.plist", [
            "Program": program, "AssociatedBundleIdentifiers": ["com.example.gone"],
        ])
        let folders = ["Library/LaunchAgents"]
        let detectors: [any Detector] = [
            LeftoverDetector(dataFolders: ["Library/Application Support"], launchFolders: folders, spotlightIDs: { ["com.acme.editor"] }),
            MalwareDetector(launchFolders: folders, cacheLocations: []),
        ]
        let scanner = DiskScanner(detectors: detectors, home: tree.url(""), applications: tree.url("Apps"),
                                  openFiles: { OpenFiles(paths: [program]) })
        let findings = try await scanner.run(.fixture(.quick)).findings
        #expect(findings.map(\.category) == (suspicious ? [.malware] : []))
        #expect(findings.map(\.risk) == (suspicious ? [.caution] : []))
        #expect(findings.flatMap(\.items).map(\.path) == (suspicious ? [path] : []))
        let stopped = try await tree.scanner(detectors).run(.fixture(.quick))
        #expect(stopped.findings.map(\.category) == (suspicious ? [.malware] : [.leftover]))
    }
}
