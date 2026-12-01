import Foundation
import os
import Testing
@testable import HDJanitor
@testable import HDJanitorCore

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

    init() throws {
        fixture = try Fixture()
        // An absolute path keeps the settings inside the fixture, out of ~/Library/Preferences.
        defaults = try #require(UserDefaults(suiteName: fixture.path("settings")))
    }

    private func model() -> ScanModel {
        let caches = [CacheLocation("small", "Small cache"), CacheLocation("large", "Large cache")]
        let scanner = DiskScanner(detectors: [CacheDetector(locations: caches)], home: fixture.url(""), applications: fixture.url("Apps"))
        return ScanModel(scanner: scanner, defaults: defaults)
    }

    private func model(_ detectors: [any Detector], showInFinder: @escaping ([URL]) -> Void = { _ in }) -> ScanModel {
        ScanModel(scanner: fixture.scanner(detectors), defaults: defaults, showInFinder: showInFinder)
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
}
