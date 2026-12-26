import Foundation
import os
import Testing
@testable import Gari
@testable import GariCore

private struct RecordingDetector: Detector {
    let id = "recording"
    let title = "Recording"
    let options = OSAllocatedUnfairLock<ScanOptions?>(initialState: nil)

    func scan(_ context: ScanContext) async {
        options.withLock { $0 = context.options }
    }
}

private struct FixedDetector: Detector {
    let id = "fixed"
    let title = "Fixed"
    let findings: [Finding]

    func scan(_ context: ScanContext) async {
        for finding in findings { context.report(finding) }
    }
}

/// The window's model, driven the way the controls drive it.
@MainActor
struct ScanModelTests {
    let fixture: Fixture
    let defaults: UserDefaults
    let trash: FakeTrash

    init() throws {
        fixture = try Fixture()
        trash = FakeTrash(folder: fixture.path("Trash"))
        // An absolute path keeps the settings inside the fixture, out of ~/Library/Preferences.
        defaults = try #require(UserDefaults(suiteName: fixture.path("settings")))
    }

    private func model() -> ScanModel {
        let caches = [CacheLocation("small", "Small cache"), CacheLocation("large", "Large cache")]
        let scanner = DiskScanner(detectors: [CacheDetector(locations: caches)], home: fixture.url(""), applications: fixture.url("Apps"),
                                  openFiles: { OpenFiles() })
        return ScanModel(scanner: scanner, mover: mover, defaults: defaults)
    }

    /// No test may reach the real Trash.
    private var mover: TrashMover {
        TrashMover(trash: trash, home: fixture.url(""), app: nil, openFiles: { OpenFiles() })
    }

    private func model(_ detectors: [any Detector], showInFinder: @escaping ([URL]) -> Void = { _ in }) -> ScanModel {
        ScanModel(scanner: fixture.scanner(detectors), mover: mover, defaults: defaults, showInFinder: showInFinder)
    }

    @Test func safetyRefusalsNameGari() {
        let cases = [
            (ScanRefusal.runningAsRoot.message, "Gari does not scan as root. Open it from your own account."),
            (MoveOutcome.skipped(.runningAsRoot).title, "Gari does not move files as root"),
            (MoveOutcome.skipped(.protected).title, "Protected: Gari never moves this location"),
        ]
        for (message, expected) in cases {
            #expect(message == expected)
        }
    }

    @Test func scanFillsTheTableLargestFirstWithCountsAndTotal() async throws {
        let small = try fixture.file("small/blob.bin", bytes: 20_000_000)
        let large = try fixture.file("large/blob.bin", bytes: 40_000_000)
        let model = model()

        model.scan()
        #expect(model.isScanning)
        await model.task?.value

        #expect(model.isScanning == false)
        #expect(model.hasScanned)
        #expect(model.visibleRows.map(\.name) == ["large", "small"])
        #expect(model.visibleRows.map(\.location) == [fixture.root, fixture.root])
        #expect(model.counts == [.cache: 2])
        #expect(model.totalCount == 2)
        #expect(model.visibleSize == Fixture.allocated(small) + Fixture.allocated(large))
    }

    @Test func filterAndSortOrderChangeTheRowsShown() async throws {
        try fixture.file("small/blob.bin", bytes: 20_000_000)
        try fixture.file("large/blob.bin", bytes: 40_000_000)
        let model = model()
        model.scan()
        await model.task?.value

        model.sortOrder = [KeyPathComparator(\FindingRow.size, order: .forward)]
        #expect(model.visibleRows.map(\.name) == ["small", "large"])

        model.filter = .unusedApp
        #expect(model.visibleRows.isEmpty)
        #expect(model.visibleSize == 0)
        #expect(model.totalCount == 2, "the counts cover every category, not only the one shown")
    }

    @Test func scopeFoldersAndDaysAreRememberedBetweenLaunches() {
        let first = model()
        #expect(first.scope == .quick)
        #expect(first.unusedAfterDays == 200)

        first.scope = .folders
        first.folders = [fixture.url("small")]
        first.unusedAfterDays = 90
        let second = model()

        #expect(second.scope == .folders)
        #expect(second.folders.map { $0.path(percentEncoded: false) } == [fixture.path("small") + "/"])
        #expect(second.unusedAfterDays == 90)
    }

    @Test(arguments: [(0, 1), (-5, 1), (365, 365), (99_999, 3650)])
    func unusedPeriodStaysWithinItsRange(entered: Int, kept: Int) {
        let model = model()

        model.unusedAfterDays = entered

        #expect(model.unusedAfterDays == kept)
    }

    @Test func foldersScopeCannotScanUntilAFolderIsChosen() {
        let model = model()
        model.scope = .folders

        #expect(model.canScan == false)
        model.folders = [fixture.url("")]
        #expect(model.canScan)
    }

    @Test func refusedScanShowsWhyAndDoesNotStart() {
        let model = model()
        model.scope = .folders
        model.folders = [fixture.url("missing")]

        model.scan()

        #expect(model.isShowingRefusal)
        #expect(model.refusal?.contains("is not a folder") == true)
        #expect(model.isScanning == false)
    }

    @Test(.timeLimit(.minutes(1)))
    func cancelStopsTheDetectorsAndKeepsWhatWasFound() async throws {
        let detector = EndlessDetector()
        let model = model([detector])

        model.scan()
        try await wait { !model.notes.isEmpty }
        #expect(model.runningDetectors == ["Endless"])
        model.cancel()
        await model.task?.value
        try await wait { detector.sawCancellation.withLock { $0 } }

        #expect(model.isScanning == false)
        #expect(model.wasCancelled)
        #expect(model.visibleRows.map(\.name) == ["found"])

        model.scan()
        #expect(model.isScanning, "a cancelled scan can be followed by another")
        #expect(model.wasCancelled == false)
        model.cancel()
        await model.task?.value
    }

    @Test(arguments: ScopeChoice.allCases)
    func scanUsesTheScopeAndDaysOfTheWindow(choice: ScopeChoice) async throws {
        let detector = RecordingDetector()
        let model = model([detector])
        model.scope = choice
        model.folders = [fixture.url("")]
        model.unusedAfterDays = 42

        model.scan()
        await model.task?.value

        let options = try #require(detector.options.withLock { $0 })
        let scope: ScanScope = switch choice {
        case .quick: .quick
        case .home: .home
        case .entireDisk: .entireDisk
        case .folders: .folders([fixture.url("")])
        }
        #expect(options.scope == scope)
        #expect(options.unusedAfterDays == 42)
        #expect(model.wasCancelled == false)
    }

    @Test func rowsOfEqualSizeKeepOneOrder() async {
        let model = model([FixedDetector(findings: [finding("/b", size: 20), finding("/a", size: 20), finding("/c", size: 30)])])

        model.scan()
        await model.task?.value

        #expect(model.visibleRows.map(\.name) == ["c", "a", "b"])
    }

    @Test func revealShowsTheRowItIsGivenAndNotTheSelectedOne() async {
        var shown: [[URL]] = []
        let model = model([FixedDetector(findings: [finding("/a", size: 2), finding("/b", size: 1)])], showInFinder: { shown.append($0) })
        model.scan()
        await model.task?.value
        model.selection = "stub:/a"

        model.reveal(["stub:/b"])
        model.revealSelection()
        model.reveal([])

        #expect(shown == [[URL(filePath: "/b")], [URL(filePath: "/a")]])
    }

    @Test func selectedRowTheFilterHidesCannotBeRevealed() async {
        let model = model([FixedDetector(findings: [finding("/a", size: 1)])])
        model.scan()
        await model.task?.value
        #expect(model.canReveal == false, "nothing is selected after a scan")

        model.selection = "stub:/a"
        #expect(model.canReveal)

        model.filter = .unusedApp
        #expect(model.canReveal == false)
    }

    private func stub(_ category: FindingCategory, _ paths: [String], size: Int64 = 1) -> Finding {
        var stub = finding(paths.joined(), size: size, items: paths)
        stub.category = category
        return stub
    }

    @Test func malwareFindingsAreCountedAndShownOnRequest() async {
        let model = model([FixedDetector(findings: [
            stub(.malware, ["/Library/LaunchAgents/a.plist"]), stub(.cache, ["/cache"], size: 1000), stub(.malware, ["/x.sh"]),
        ])])
        #expect(model.malwareCount == 0)

        model.scan()
        await model.task?.value
        #expect(model.malwareCount == 2)

        model.showMalware()

        #expect(model.filter == .malware)
        #expect(model.visibleRows.map(\.name) == ["a.plist", "x.sh"])
    }

    @Test(arguments: [
        (FindingCategory.leftover, ["/l/Caches/com.example.Gone", "/l/Preferences/com.example.Gone.plist"], "com.example.Gone (2 items)"),
        (.leftover, ["/l/Preferences/com.example.Gone.plist"], "com.example.Gone.plist"),
        (.duplicate, ["/a/movie.mov", "/b/movie 2.mov"], "movie.mov (2 copies)"),
        (.duplicate, ["/a/movie.mov"], "movie.mov"),
        (.unusedFile, ["/a/x", "/a/y", "/a/z"], "3 files"),
    ])
    func rowIsNamedAfterWhatItHolds(category: FindingCategory, paths: [String], name: String) {
        #expect(FindingRow(stub(category, paths)).name == name)
    }

    @Test(arguments: [
        (FindingCategory.leftover, ["/l/Caches/com.example.Gone", "/l/Preferences/com.example.Gone.plist"]),
        (.duplicate, ["/a/movie.mov", "/b/movie.mov"]),
    ])
    func revealShowsEachItemOfAFindingWhoseItemsLieApart(category: FindingCategory, paths: [String]) async {
        var shown: [[URL]] = []
        let finding = stub(category, paths)
        let model = model([FixedDetector(findings: [finding])], showInFinder: { shown.append($0) })
        model.scan()
        await model.task?.value

        model.reveal([finding.id])

        #expect(shown == [paths.map { URL(filePath: $0) }])
    }

    // MARK: Picking and moving

    private func stub(_ path: String, risk: RiskTier, needsAdmin: Bool = false, size: Int64 = 1) -> Finding {
        var stub = finding(path, size: size)
        stub.risk = risk
        stub.needsAdmin = needsAdmin
        return stub
    }

    private func scanned(_ findings: [Finding]) async -> ScanModel {
        let model = model([FixedDetector(findings: findings)])
        model.scan()
        await model.task?.value
        return model
    }

    @Test func findingThatNeedsAdministratorRightsCannotBeCheckedAndSelectAllLeavesItOut() async {
        let model = await scanned([stub("/open", risk: .safe), stub("/locked", risk: .safe, needsAdmin: true)])
        #expect(model.checked.isEmpty, "nothing is selected after a scan")

        model[isChecked: "stub:/locked"] = true
        #expect(model.checked.isEmpty)

        model.areAllShownChecked = true
        #expect(model.checked == ["stub:/open"])
        #expect(model.areAllShownChecked)

        model.areAllShownChecked = false
        #expect(model.checked.isEmpty)
    }

    @Test func riskFilterNarrowsTheRowsAndSelectAllFollowsIt() async {
        let model = await scanned([
            stub("/safe", risk: .safe, size: 4), stub("/review", risk: .review, size: 2), stub("/caution", risk: .caution),
        ])

        model.riskFilter = .safe
        #expect(model.visibleRows.map(\.name) == ["safe"])
        model.areAllShownChecked = true
        #expect(model.checked == ["stub:/safe"])

        model.riskFilter = .review
        #expect(model.areAllShownChecked == false)
        model[isChecked: "stub:/review"] = true
        #expect(model.checkedRows.map(\.name) == ["review"], "a check the filters hide is not counted")

        model.areAllShownChecked = false
        model.riskFilter = nil
        #expect(model.checkedRows.map(\.name) == ["safe"], "and Select All leaves it alone")
    }

    @Test func moveTakesOnlyWhatIsCheckedAndShown() async throws {
        let model = await scanned([stub("/safe", risk: .safe), stub("/review", risk: .review)])
        model.areAllShownChecked = true
        model.riskFilter = .review
        #expect(model.canMoveToTrash)

        model.askToMove()

        #expect(model.pendingMove?.findings.map(\.id) == ["stub:/review"])
        #expect(model.canScan == false, "nothing else starts while the sheet is open")
        model.areAllShownChecked = false
        #expect(model.checked.count == 2, "and nothing can be checked or unchecked")
    }

    @Test func nothingToMoveWhenTheCheckedRowsAreHidden() async {
        let model = await scanned([stub("/safe", risk: .safe), stub("/review", risk: .review)])
        model[isChecked: "stub:/safe"] = true
        model.riskFilter = .review

        #expect(model.canMoveToTrash == false)
        model.askToMove()
        #expect(model.pendingMove == nil)
    }

    @Test func cautionItemsNeedASecondYes() async throws {
        let model = await scanned([stub("/caution", risk: .caution), stub("/safe", risk: .safe)])
        model.areAllShownChecked = true
        model.askToMove()
        #expect(try #require(model.pendingMove).caution == ["/caution"])

        model.confirmMove()
        #expect(model.isMoving == false && model.moveTask == nil)

        model.acknowledgesCaution = true
        model.confirmMove()
        #expect(model.isMoving)
        await model.moveTask?.value
        #expect(model.moveResults?.count == 2)

        // The yes does not carry over to the next move.
        model.pendingMove = nil
        model.areAllShownChecked = true
        model.askToMove()
        #expect(model.acknowledgesCaution == false)
    }

    @Test func cancelledConfirmationMovesNothingAndKeepsTheChecks() async {
        let model = await scanned([stub("/safe", risk: .safe)])
        model.areAllShownChecked = true
        model.askToMove()

        model.cancelMove()

        #expect(model.pendingMove == nil)
        #expect(model.moveTask == nil && trash.moved.isEmpty)
        #expect(model.checked == ["stub:/safe"])
    }

    @Test func movedFindingsLeaveTheListAndTheTotalsFollow() async throws {
        let small = try fixture.file("small/blob.bin", bytes: 20_000_000)
        let large = try fixture.file("large/blob.bin", bytes: 40_000_000)
        let model = model()
        model.scan()
        await model.task?.value
        model[isChecked: "cache:" + fixture.path("large")] = true
        #expect(model.checkedRows.reduce(0) { $0 + $1.size } == Fixture.allocated(large))

        model.askToMove()
        model.confirmMove()
        await model.moveTask?.value

        #expect(trash.moved == [fixture.path("large")])
        #expect(model.moveResults?.map(\.outcome) == [.moved])
        #expect(model.movedSoFar == 1)
        #expect(model.visibleRows.map(\.name) == ["small"])
        #expect(model.totalCount == 1)
        #expect(model.visibleSize == Fixture.allocated(small))
        #expect(model.checked.isEmpty)
        #expect(model.pendingMove != nil, "the sheet stays up with the results")
    }

    @Test func skippedFindingStaysInTheListAndASecondScanClearsTheChecks() async throws {
        try fixture.file("small/blob.bin", bytes: 20_000_000)
        let model = model()
        model.scan()
        await model.task?.value
        try fixture.file("small/new.bin")
        model.areAllShownChecked = true
        model.askToMove()
        model.confirmMove()
        await model.moveTask?.value

        #expect(model.moveResults?.map(\.outcome) == [.skipped(.changed)])
        #expect(model.visibleRows.map(\.name) == ["small"])

        model.pendingMove = nil
        model.areAllShownChecked = true
        model.scan()
        await model.task?.value
        #expect(model.checked.isEmpty)
    }

    @Test func appRowKeepsItsNameAndWhatStaysAfterTheAppMovedIsALeftover() async throws {
        try fixture.app("Apps/Old.app", id: "com.example.Old")
        let data = try fixture.file("Library/Preferences/com.example.Old.plist")
        var items: [FindingItem] = []
        for path in [fixture.path("Apps/Old.app"), data] {
            items.append(FindingItem(url: URL(filePath: path), fingerprint: try #require(await measure(path, rules: WalkRules())).fingerprint))
        }
        let model = await scanned([Finding(id: "unused:app", category: .unusedApp, items: items, size: 1, risk: .caution,
                                           reason: "", detector: "fixed", needsAdmin: false)])
        #expect(model.visibleRows.map(\.name) == ["Old.app (and 1 item)"])
        #expect(model.visibleRows.map(\.location) == [displayPath(fixture.url("Apps"))])

        try Data(repeating: 1, count: 9000).write(to: URL(filePath: data))
        model.areAllShownChecked = true
        model.askToMove()
        model.acknowledgesCaution = true
        model.confirmMove()
        await model.moveTask?.value

        #expect(model.moveResults?.map(\.outcome) == [.moved, .skipped(.changed)])
        #expect(model.visibleRows.map(\.name) == ["com.example.Old.plist"])
        #expect(model.visibleRows.map(\.category) == ["Leftover"])
    }

    // MARK: Admin mode

    /// A model whose admin mode starts the stand-in helper at once.
    private func adminModel(_ findings: [Finding], helper: FakeHelper) async throws -> ScanModel {
        let mover = TrashMover(trash: trash, home: fixture.url("home"), app: nil, openFiles: { OpenFiles() })
        let model = ScanModel(scanner: fixture.scanner([FixedDetector(findings: findings)]), mover: mover, defaults: defaults,
                              startHelper: { _, _ in .started(helper) })
        model.scan()
        await model.task?.value
        return model
    }

    @Test func adminFindingIsCheckableOnlyInAdminMode() async throws {
        let helper = FakeHelper(home: fixture.path("home"))
        let model = try await adminModel([stub("/open", risk: .safe), stub("/locked", risk: .safe, needsAdmin: true)], helper: helper)

        model[isChecked: "stub:/locked"] = true
        model.areAllShownChecked = true
        #expect(model.checked == ["stub:/open"], "standard mode: the lock stays and it cannot be checked")

        model.enterAdmin(password: "secret")
        await model.adminTask?.value
        #expect(model.isAdmin)
        model[isChecked: "stub:/locked"] = true
        #expect(model.checked == ["stub:/open", "stub:/locked"])
        model.areAllShownChecked = false
        model.areAllShownChecked = true
        #expect(model.checked == ["stub:/open", "stub:/locked"], "Select All takes it in admin mode")

        model.leaveAdmin()
        #expect(model.isAdmin == false)
        #expect(helper.stopped)
        #expect(model.checked == ["stub:/open"])
    }

    @Test func confirmedAdminFindingMovesInAdminMode() async throws {
        try fixture.folder("home/.Trash")
        try fixture.file("Library/Application Support/RootOwned/data.bin")
        let path = fixture.path("Library/Application Support/RootOwned")
        let measured = try #require(await measure(path, rules: WalkRules()))
        let item = FindingItem(url: URL(filePath: path), fingerprint: measured.fingerprint)
        let admin = Finding(id: "unused:" + path, category: .unusedFolder, items: [item], size: measured.size, risk: .caution,
                            reason: "", detector: "fixed", needsAdmin: true)
        chmod(fixture.path("Library/Application Support"), 0o555)
        let helper = FakeHelper(home: fixture.path("home"), locked: [fixture.path("Library/Application Support")])
        let model = try await adminModel([admin], helper: helper)
        model.enterAdmin(password: "secret")
        await model.adminTask?.value
        model[isChecked: admin.id] = true

        // A cancelled confirmation moves nothing.
        model.askToMove()
        model.cancelMove()
        #expect(FileManager.default.fileExists(atPath: path))
        #expect(helper.requests.contains { if case .move = $0 { true } else { false } } == false)

        model.askToMove()
        let pending = try #require(model.pendingMove)
        #expect(pending.needsAdmin == [displayPath(URL(filePath: path))], "the confirmation names it under Needs administrator rights")
        model.acknowledgesCaution = true
        model.confirmMove()
        await model.moveTask?.value

        #expect(model.moveResults?.map(\.outcome) == [.moved])
        #expect(FileManager.default.fileExists(atPath: path) == false)
        #expect(FileManager.default.fileExists(atPath: fixture.path("home/.Trash/RootOwned/data.bin")), "into the owner's own Trash")
        #expect(trash.moved.isEmpty, "through the helper, not as the owner")
        #expect(model.visibleRows.isEmpty)
    }

    @Test func confirmationNamesWhatMovesByRisk() {
        let home = URL(filePath: "/Users/me")
        func stub(_ category: FindingCategory, _ risk: RiskTier, _ paths: [String], size: Int64) -> Finding {
            var stub = self.stub(category, paths, size: size)
            stub.risk = risk
            return stub
        }
        let pending = PendingMove([
            stub(.cache, .safe, ["/Users/me/Library/Caches/a"], size: 5), stub(.cache, .safe, ["/Users/me/.cache/b"], size: 7),
            stub(.unusedFolder, .review, ["/Users/me/Downloads/old"], size: 3),
            stub(.unusedFile, .review, ["/Users/me/Downloads/x", "/Users/me/Downloads/y"], size: 2),
            stub(.duplicate, .review, ["/Users/me/a/copy.mov", "/Users/me/b/copy.mov"], size: 4),
            stub(.leftover, .caution, ["/Library/Preferences/com.example.gone.plist", "/Users/me/Library/Caches/com.example.gone"], size: 1),
            stub(.malware, .caution, ["/Users/me/Library/LaunchAgents/odd.plist"], size: 1),
            stub(.unusedApp, .caution, ["/Applications/Old.app", "/Users/me/Library/Preferences/com.example.old.plist"], size: 6),
        ], home: home)

        #expect(pending.totals.map(\.risk) == [.safe, .review, .caution])
        #expect(pending.totals.map(\.count) == [2, 3, 3])
        #expect(pending.totals.map(\.size) == [12, 9, 8])
        #expect(pending.review == ["~/Downloads/old", "~/Downloads: 2 files", "~/a/copy.mov", "~/b/copy.mov"])
        #expect(pending.caution == ["/Library/Preferences/com.example.gone.plist", "~/Library/Caches/com.example.gone",
                                    "~/Library/LaunchAgents/odd.plist", "/Applications/Old.app",
                                    "~/Library/Preferences/com.example.old.plist"])
        #expect(pending.hasLaunchItem)
        #expect(PendingMove([stub(.cache, .safe, ["/Users/me/Library/Caches/a"], size: 5)], home: home).hasLaunchItem == false)
    }
}
