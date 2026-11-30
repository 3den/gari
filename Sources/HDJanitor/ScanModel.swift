import AppKit
import HDJanitorCore
import Observation

/// The window's state: what to scan, the running scan, and its results.
@MainActor
@Observable
final class ScanModel {
    var scope: ScopeChoice { didSet { defaults.set(scope.rawValue, forKey: Key.scope) } }
    var folders: [URL] { didSet { defaults.set(folders.map { $0.path(percentEncoded: false) }, forKey: Key.folders) } }
    var unusedAfterDays: Int {
        didSet {
            let clamped = min(max(unusedAfterDays, 1), 3650)
            if clamped != unusedAfterDays { unusedAfterDays = clamped }
            defaults.set(clamped, forKey: Key.days)
        }
    }

    var filter: FindingCategory? { didSet { refresh() } }
    var sortOrder = [KeyPathComparator(\FindingRow.size, order: .reverse)] { didSet { refresh() } }
    var selection: FindingRow.ID?
    var refusal: String?
    var isShowingRefusal = false

    private(set) var visibleRows: [FindingRow] = []
    private(set) var visibleSize: Int64 = 0
    private(set) var counts: [FindingCategory: Int] = [:]
    private(set) var notes: [ScanNote] = []
    private(set) var isScanning = false
    private(set) var hasScanned = false
    private(set) var runningDetectors: [String] = []
    private(set) var examined = 0
    private(set) var currentLocation = ""

    @ObservationIgnored private var rows: [FindingRow] = []
    /// The running scan. Tests await it.
    @ObservationIgnored private(set) var task: Task<Void, Never>?
    @ObservationIgnored private let scanner: DiskScanner
    @ObservationIgnored private let defaults: UserDefaults

    private enum Key {
        static let scope = "scope"
        static let folders = "folders"
        static let days = "unusedAfterDays"
    }

    init(scanner: DiskScanner = DiskScanner(), defaults: UserDefaults = .standard) {
        self.scanner = scanner
        self.defaults = defaults
        scope = defaults.string(forKey: Key.scope).flatMap(ScopeChoice.init) ?? .quick
        folders = (defaults.stringArray(forKey: Key.folders) ?? []).map { URL(filePath: $0, directoryHint: .isDirectory) }
        let days = defaults.integer(forKey: Key.days)
        unusedAfterDays = days > 0 ? days : ScanOptions().unusedAfterDays
    }

    var canScan: Bool {
        !isScanning && (scope != .folders || !folders.isEmpty)
    }

    var totalCount: Int {
        counts.values.reduce(0, +)
    }

    func scan() {
        guard canScan else { return }
        var options = ScanOptions()
        options.unusedAfterDays = unusedAfterDays
        switch scope {
        case .quick: options.scope = .quick
        case .home: options.scope = .home
        case .entireDisk: options.scope = .entireDisk
        case .folders: options.scope = .folders(folders)
        }
        let events: AsyncStream<ScanEvent>
        do {
            events = try scanner.scan(options)
        } catch {
            refusal = error.message
            isShowingRefusal = true
            return
        }

        rows = []
        notes = []
        selection = nil
        examined = 0
        examinedByDetector = [:]
        currentLocation = ""
        runningDetectors = []
        isScanning = true
        refresh()
        task = Task {
            var lastRefresh = ContinuousClock.now
            for await event in events {
                apply(event)
                // Sorting on every finding would stall the window during a large scan.
                if ContinuousClock.now - lastRefresh > .milliseconds(300) {
                    refresh()
                    lastRefresh = .now
                }
            }
            refresh()
            runningDetectors = []
            isScanning = false
            hasScanned = true
        }
    }

    func cancel() {
        task?.cancel()
    }

    func revealSelection() {
        guard let row = visibleRows.first(where: { $0.id == selection }) else { return }
        reveal(row)
    }

    func reveal(_ row: FindingRow) {
        NSWorkspace.shared.activateFileViewerSelecting([row.finding.location])
    }

    private func apply(_ event: ScanEvent) {
        switch event {
        case .started(let detector):
            runningDetectors.append(title(of: detector))
        case .finished(let detector):
            runningDetectors.removeAll { $0 == title(of: detector) }
        case .finding(let finding):
            rows.append(FindingRow(finding))
        case .note(let note):
            notes.append(note)
        case .progress(let progress):
            examined += progress.examined - (examinedByDetector[progress.detector] ?? 0)
            examinedByDetector[progress.detector] = progress.examined
            currentLocation = displayPath(progress.location)
        }
    }

    @ObservationIgnored private var examinedByDetector: [String: Int] = [:]

    private func title(of detector: String) -> String {
        scanner.detectors.first { $0.id == detector }?.title ?? detector
    }

    /// Rebuilds the table's rows from the findings, the filter, and the sort order.
    private func refresh() {
        counts = Dictionary(grouping: rows, by: \.finding.category).mapValues(\.count)
        let shown = filter.map { category in rows.filter { $0.finding.category == category } } ?? rows
        visibleRows = shown.sorted(using: sortOrder)
        visibleSize = shown.reduce(0) { $0 + $1.size }
    }
}
