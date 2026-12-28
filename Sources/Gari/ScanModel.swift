import AppKit
import GariCore
import Observation

/// The Findings section's state: what to scan, the running scan, its results, what the owner checked, and the move to the Trash.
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
    var riskFilter: RiskTier? { didSet { refresh() } }
    var sortOrder = [KeyPathComparator(\FindingRow.size, order: .reverse)] { didSet { refresh() } }
    var selection: FindingRow.ID?
    var refusal: String?
    var isShowingRefusal = false
    /// The move the Trash sheet asks about, runs, and reports. Dismissing the sheet clears it.
    var pendingMove: PendingMove?
    /// The owner's second yes, which the caution items of a move need.
    var acknowledgesCaution = false

    private(set) var visibleRows: [FindingRow] = []
    private(set) var visibleSize: Int64 = 0
    private(set) var counts: [FindingCategory: Int] = [:]
    private(set) var notes: [ScanNote] = []
    private(set) var isScanning = false
    private(set) var hasScanned = false
    /// The last scan was stopped before it finished.
    private(set) var wasCancelled = false
    private(set) var runningDetectors: [String] = []
    private(set) var examined = 0
    private(set) var currentLocation = ""
    /// The findings whose checkbox is on. The filters can hide some of them.
    private(set) var checked: Set<FindingRow.ID> = []
    private(set) var isMoving = false
    /// How many items of the running move are done.
    private(set) var movedSoFar = 0
    /// What the last move did with each item. Nil until it ends.
    private(set) var moveResults: [MoveResult]?

    @ObservationIgnored private var rows: [FindingRow] = []
    /// The running scan. Tests await it.
    @ObservationIgnored private(set) var task: Task<Void, Never>?
    /// The running move. Tests await it.
    @ObservationIgnored private(set) var moveTask: Task<Void, Never>?
    @ObservationIgnored private let scanner: DiskScanner
    @ObservationIgnored private let mover: TrashMover
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let showInFinder: ([URL]) -> Void
    @ObservationIgnored private let showTrash: () -> Void
    @ObservationIgnored private let checkHelper: @Sendable () async -> HelperTrust
    typealias StartHelper = @Sendable (_ password: String, _ onExit: @escaping @Sendable () -> Void) async -> HelperStart
    @ObservationIgnored private let startHelper: StartHelper?

    private enum Key {
        static let scope = "scope"
        static let folders = "folders"
        static let days = "unusedAfterDays"
    }

    init(scanner: DiskScanner = DiskScanner(), mover: TrashMover = TrashMover(), defaults: UserDefaults = .standard,
         showInFinder: @escaping ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) },
         showTrash: @escaping () -> Void = { NSWorkspace.shared.open(URL.trashDirectory) },
         checkHelper: @escaping @Sendable () async -> HelperTrust = HelperTrust.check,
         startHelper: StartHelper? = nil) {
        self.scanner = scanner
        self.mover = mover
        self.defaults = defaults
        self.showInFinder = showInFinder
        self.showTrash = showTrash
        self.checkHelper = checkHelper
        self.startHelper = startHelper
        scope = defaults.string(forKey: Key.scope).flatMap(ScopeChoice.init) ?? .quick
        folders = (defaults.stringArray(forKey: Key.folders) ?? []).map { URL(filePath: $0, directoryHint: .isDirectory) }
        let days = defaults.integer(forKey: Key.days)
        unusedAfterDays = days > 0 ? days : ScanOptions().unusedAfterDays
    }

    var canScan: Bool {
        !isScanning && pendingMove == nil && (scope != .folders || !folders.isEmpty)
    }

    /// The filter can hide the selected row.
    var canReveal: Bool {
        visibleRows.contains { $0.id == selection }
    }

    var totalCount: Int {
        counts.values.reduce(0, +)
    }

    var malwareCount: Int {
        counts[.malware] ?? 0
    }

    func showMalware() {
        riskFilter = nil
        filter = .malware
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
            events = try scanner.scan(options, helper: helper)
        } catch {
            refusal = error.message
            isShowingRefusal = true
            return
        }

        rows = []
        notes = []
        selection = nil
        checked = []
        examined = 0
        examinedByDetector = [:]
        currentLocation = ""
        runningDetectors = []
        isScanning = true
        wasCancelled = false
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
            wasCancelled = Task.isCancelled
        }
    }

    func cancel() {
        task?.cancel()
    }

    func revealSelection() {
        if let selection { reveal([selection]) }
    }

    func reveal(_ ids: Set<FindingRow.ID>) {
        let urls = visibleRows.filter { ids.contains($0.id) }.flatMap(\.finding.revealed)
        if !urls.isEmpty { showInFinder(urls) }
    }

    // MARK: Picking

    subscript(isChecked id: FindingRow.ID) -> Bool {
        get { checked.contains(id) }
        set {
            if !newValue {
                checked.remove(id)
            } else if visibleRows.contains(where: { $0.id == id && canCheck($0) }) {
                checked.insert(id)
            }
        }
    }

    /// A finding that needs administrator rights moves only in admin mode. Rows move during a scan, so nothing can be
    /// checked then.
    func canCheck(_ row: FindingRow) -> Bool {
        (!row.finding.needsAdmin || isAdmin) && !isScanning && pendingMove == nil
    }

    var canSelectAll: Bool {
        visibleRows.contains(where: canCheck)
    }

    /// Whether every row the filters show is checked. Setting it checks or unchecks those rows and no others.
    var areAllShownChecked: Bool {
        get { canSelectAll && visibleRows.filter(canCheck).allSatisfy { checked.contains($0.id) } }
        set {
            let shown = visibleRows.filter(canCheck).map(\.id)
            if newValue { checked.formUnion(shown) } else { checked.subtract(shown) }
        }
    }

    /// What Move to Trash takes: the rows that are checked and shown. A check that the filters hide waits.
    var checkedRows: [FindingRow] {
        visibleRows.filter { checked.contains($0.id) }
    }

    // MARK: Moving to the Trash

    var canMoveToTrash: Bool {
        !isScanning && pendingMove == nil && visibleRows.contains { checked.contains($0.id) }
    }

    /// Opens the confirmation. Nothing moves before `confirmMove`.
    func askToMove() {
        guard canMoveToTrash else { return }
        acknowledgesCaution = false
        moveResults = nil
        pendingMove = PendingMove(checkedRows.map(\.finding))
    }

    /// Moves what the confirmation showed, and nothing checked since.
    func confirmMove() {
        guard let pendingMove, !isMoving, moveResults == nil, pendingMove.caution.isEmpty || acknowledgesCaution else { return }
        isMoving = true
        movedSoFar = 0
        moveTask = Task {
            let results = await mover.move(pendingMove.findings, helper: helper) { [weak self] _ in self?.movedSoFar += 1 }
            // Whatever lay inside a moved item is gone with it, whether or not it was checked.
            let gone = results.moved.map(\.url)
            if !gone.isEmpty { rows = rows.compactMap { $0.finding.without(gone).map(FindingRow.init) } }
            checked.subtract(pendingMove.findings.map(\.id))
            checked.formIntersection(rows.map(\.id))
            refresh()
            if !visibleRows.contains(where: { $0.id == selection }) { selection = nil }
            isMoving = false
            moveResults = results
        }
    }

    /// Before the move starts this closes the sheet. During it, the move stops after the current item.
    func cancelMove() {
        if isMoving { moveTask?.cancel() } else { pendingMove = nil }
    }

    func openTrash() {
        showTrash()
    }

    // MARK: Admin mode

    /// The helper that reads and moves as administrator. Nil in standard mode.
    private(set) var helper: (any AdminHelper)?
    var isAdmin: Bool { helper != nil }
    var isShowingAdminSheet = false {
        didSet {
            if !isShowingAdminSheet {
                adminTask?.cancel()
                adminTrust = nil
            }
        }
    }
    private(set) var adminTrust: HelperTrust?
    private(set) var isEnteringAdmin = false
    private(set) var isWrongAdminPassword = false
    /// Why the helper did not start, other than a wrong password.
    private(set) var adminFailure: String?
    /// The current trust check or helper launch. Tests await it.
    @ObservationIgnored private(set) var adminTask: Task<Void, Never>?
    /// Counts the entries to admin mode, so that a helper that ends late cannot end a later one.
    @ObservationIgnored private var adminSession = 0

    /// Neither a scan nor a move changes mode midway.
    var canChangeAdminMode: Bool {
        !isScanning && !isMoving
    }

    func showAdminSheet() {
        guard canChangeAdminMode else { return }
        isWrongAdminPassword = false
        adminFailure = nil
        isShowingAdminSheet = true
        if !isAdmin { checkAdminHelper() }
    }

    func checkAdminHelper() {
        guard isShowingAdminSheet, !isAdmin, !isEnteringAdmin else { return }
        adminTask?.cancel()
        adminTrust = nil
        adminTask = Task {
            let trust = await checkHelper()
            guard !Task.isCancelled, isShowingAdminSheet else { return }
            adminTrust = trust
        }
    }

    func closeAdminSheet() {
        if !isEnteringAdmin { isShowingAdminSheet = false }
    }

    /// Starts the helper with the password, which goes to `sudo` and is not kept here.
    func enterAdmin(password: String) {
        // Only model tests with an injected launcher can enter without opening the sheet.
        guard !isAdmin, !isEnteringAdmin, canChangeAdminMode, !password.isEmpty,
              isShowingAdminSheet ? adminTrust == .ready : startHelper != nil else { return }
        isEnteringAdmin = true
        isWrongAdminPassword = false
        adminFailure = nil
        adminSession += 1
        let session = adminSession
        adminTask = Task {
            let launch = startHelper ?? HelperProcess.start(password:onExit:)
            let start = await launch(password) { [weak self] in
                Task { @MainActor in self?.helperEnded(session) }
            }
            isEnteringAdmin = false
            switch start {
            case .started(let helper):
                guard !Task.isCancelled else {
                    helper.stop()
                    adminFailure = "The helper exited during startup."
                    return
                }
                self.helper = helper
                isShowingAdminSheet = false
            case .wrongPassword:
                isWrongAdminPassword = true
            case .untrusted(let trust):
                adminTrust = trust
            case .failed(let message):
                adminFailure = message.isEmpty ? "The helper did not start." : message
            }
        }
    }

    func leaveAdmin() {
        helper?.stop()
        helperEnded()
        isShowingAdminSheet = false
    }

    /// Standard mode again: what only admin mode can move is unchecked.
    private func helperEnded(_ session: Int? = nil) {
        guard session.map({ $0 == adminSession }) ?? true else { return }
        // The helper can exit after sending ready but before the launch task resumes on the main actor.
        if isEnteringAdmin { adminTask?.cancel() }
        guard isAdmin else { return }
        helper = nil
        isShowingAdminSheet = false
        checked.subtract(rows.filter(\.finding.needsAdmin).map(\.id))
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
        let shown = rows.filter { row in
            (filter == nil || row.finding.category == filter) && (riskFilter == nil || row.finding.risk == riskFilter)
        }
        // The id keeps rows that are equal in the sorted column in one order from scan to scan.
        visibleRows = shown.sorted(using: sortOrder + [KeyPathComparator(\.id)])
        visibleSize = shown.reduce(0) { $0 + $1.size }
    }
}
