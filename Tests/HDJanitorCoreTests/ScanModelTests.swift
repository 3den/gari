import Foundation
import Testing
@testable import HDJanitor
@testable import HDJanitorCore

/// The window's model, driven the way the controls drive it.
@MainActor
struct ScanModelTests {
    let fixture: Fixture
    let defaults: UserDefaults
    let suite = "hdjanitor-tests-\(UUID().uuidString)"

    init() throws {
        fixture = try Fixture()
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    private func model() -> ScanModel {
        let caches = [CacheLocation("small", "Small cache"), CacheLocation("large", "Large cache")]
        let scanner = DiskScanner(detectors: [CacheDetector(locations: caches)], home: fixture.url(""), applications: fixture.url("Apps"))
        return ScanModel(scanner: scanner, defaults: defaults)
    }

    private func cleanUp() {
        defaults.removePersistentDomain(forName: suite)
    }

    @Test func scanFillsTheTableLargestFirstWithCountsAndTotal() async throws {
        defer { cleanUp() }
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
        defer { cleanUp() }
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
        defer { cleanUp() }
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
        defer { cleanUp() }
        let model = model()

        model.unusedAfterDays = entered

        #expect(model.unusedAfterDays == kept)
    }

    @Test func foldersScopeCannotScanUntilAFolderIsChosen() {
        defer { cleanUp() }
        let model = model()
        model.scope = .folders

        #expect(model.canScan == false)
        model.folders = [fixture.url("")]
        #expect(model.canScan)
    }

    @Test func refusedScanShowsWhyAndDoesNotStart() {
        defer { cleanUp() }
        let model = model()
        model.scope = .folders
        model.folders = [fixture.url("missing")]

        model.scan()

        #expect(model.isShowingRefusal)
        #expect(model.refusal?.contains("is not a folder") == true)
        #expect(model.isScanning == false)
    }

    @Test func cancelStopsTheScan() async throws {
        defer { cleanUp() }
        try fixture.file("large/blob.bin", bytes: 20_000_000)
        let model = model()

        model.scan()
        model.cancel()
        await model.task?.value

        #expect(model.isScanning == false)
    }
}
