import AppKit
import HDJanitorCore
import Observation

/// The Time Machine section's state: what is excluded, what is suggested, what the owner picked, and the last change.
@MainActor
@Observable
final class TimeMachineModel {
    var sortOrder = [KeyPathComparator(\TimeMachineRow.sortSize, order: .reverse)] { didSet { rebuild() } }
    /// The highlighted rows, which Space checks and Reveal in Finder shows.
    var selection: Set<TimeMachineRow.ID> = []
    var isShowingAccessAlert = false
    /// The change the password sheet asks about. Dismissing the sheet clears it.
    var pending: PendingChange?

    private(set) var suggested: [TimeMachineRow] = []
    private(set) var excluded: [TimeMachineRow] = []
    private(set) var excludedCount = 0
    private(set) var excludedSize: Int64 = 0
    /// Why the list cannot be shown.
    private(set) var problem: ExclusionListError?
    private(set) var hasLoaded = false
    private(set) var isLoading = false
    private(set) var isApplying = false
    private(set) var isWrongPassword = false
    /// What the last change did, in one line.
    private(set) var result: String?
    private(set) var failures: [ScanNote] = []
    private(set) var stillExcluded: [ScanNote] = []
    private(set) var notes: [ScanNote] = []
    /// The paths whose checkbox is on.
    private(set) var checked: Set<String> = []

    @ObservationIgnored private var suggestions: [String: BackupStatus] = [:]
    @ObservationIgnored private var exclusions: [String: BackupStatus] = [:]
    /// A path without an entry is still being measured. One with a nil entry cannot be.
    @ObservationIgnored private var sizes: [String: Int64?] = [:]
    /// The running work. Tests await it.
    @ObservationIgnored private(set) var task: Task<Void, Never>?
    @ObservationIgnored private let timeMachine: TimeMachine
    @ObservationIgnored private let showInFinder: ([URL]) -> Void

    init(timeMachine: TimeMachine = TimeMachine(),
         showInFinder: @escaping ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) }) {
        self.timeMachine = timeMachine
        self.showInFinder = showInFinder
    }

    var isBusy: Bool { isLoading || isApplying }

    // MARK: Picking

    /// A group is checked when all of its folders are.
    subscript(isChecked paths: [String]) -> Bool {
        get { checked.isSuperset(of: paths) }
        set { if newValue { checked.formUnion(paths) } else { checked.subtract(paths) } }
    }

    /// Rows move while sizes arrive, so nothing can be checked then.
    func canCheck(_ row: TimeMachineRow) -> Bool {
        !isBusy && row.status != .unknown
    }

    /// Checks the highlighted rows, or unchecks them when all are checked.
    func toggleSelection() {
        let rows = rows(selection).filter(canCheck)
        let check = !rows.allSatisfy { self[isChecked: $0.paths] }
        for row in rows { self[isChecked: row.paths] = check }
    }

    var checkedSuggestions: [TimeMachineRow] { suggested.filter { checked.contains($0.id) } }
    var checkedExclusions: [TimeMachineRow] { excluded.flatMap { $0.children.isEmpty ? [$0] : $0.children }.filter { checked.contains($0.id) } }
    var canExcludeChecked: Bool { !isBusy && !checkedSuggestions.isEmpty }
    var canIncludeChecked: Bool { !isBusy && !checkedExclusions.isEmpty }

    /// The rows the table shows under these ids, children of a group included.
    private func rows(_ ids: Set<TimeMachineRow.ID>) -> [TimeMachineRow] {
        (suggested + excluded).flatMap { [$0] + $0.children }.filter { ids.contains($0.id) }
    }

    // MARK: Changing

    // Each of these asks for the password. Nothing changes before `confirm`.

    func excludeChecked() { ask(.exclude, for: checkedSuggestions.map(\.id)) }
    func includeChecked() { ask(.include, for: checkedExclusions.map(\.id)) }
    func exclude(_ ids: Set<TimeMachineRow.ID>) { ask(.exclude, for: excludable(ids)) }
    func include(_ ids: Set<TimeMachineRow.ID>) { ask(.include, for: includable(ids)) }
    func canExclude(_ ids: Set<TimeMachineRow.ID>) -> Bool { !isBusy && !excludable(ids).isEmpty }
    func canInclude(_ ids: Set<TimeMachineRow.ID>) -> Bool { !isBusy && !includable(ids).isEmpty }

    private func excludable(_ ids: Set<TimeMachineRow.ID>) -> [String] {
        paths(ids).filter { suggestions[$0] == .included }
    }

    private func includable(_ ids: Set<TimeMachineRow.ID>) -> [String] {
        paths(ids).filter { exclusions[$0] != nil }
    }

    /// A group and one of its folders can both be highlighted, so repeats are dropped.
    private func paths(_ ids: Set<TimeMachineRow.ID>) -> [String] {
        Set(rows(ids).flatMap(\.paths)).sorted()
    }

    private func ask(_ change: ExclusionChange, for paths: [String]) {
        guard !isBusy, pending == nil, !paths.isEmpty else { return }
        isWrongPassword = false
        pending = PendingChange(change: change, paths: paths)
    }

    func cancelPending() {
        if !isApplying { pending = nil }
    }

    /// Runs the pending change. The password goes to the change and is not kept here.
    func confirm(password: String) {
        guard let pending, !isBusy, !password.isEmpty else { return }
        clearResult()
        isWrongPassword = false
        isApplying = true
        task = Task {
            let outcome = await timeMachine.apply(pending.change, to: pending.paths, password: password)
            isApplying = false
            isWrongPassword = outcome.isWrongPassword
            // The sheet stays open for another try.
            guard !outcome.isWrongPassword else { return }
            self.pending = nil
            show(outcome, of: pending.change)
            checked.subtract(outcome.changed)
            await load()
        }
    }

    private func show(_ outcome: ExclusionOutcome, of change: ExclusionChange) {
        let count = outcome.changed.count
        if count > 0 {
            result = switch change {
            case .exclude: "Excluded \(count.formatted()) \(count == 1 ? "folder" : "folders")."
            case .include: "Removed \(count.formatted()) \(count == 1 ? "exclusion" : "exclusions")."
            }
        }
        failures = outcome.failures
        stillExcluded = outcome.stillExcluded
        isShowingAccessAlert = outcome.needsFullDiskAccess
    }

    private func clearResult() {
        result = nil
        failures = []
        stillExcluded = []
    }

    // MARK: Loading

    func loadIfNeeded() {
        if !hasLoaded { refresh() }
    }

    /// Reads the list, the suggestions, the statuses, and the sizes again.
    func refresh() {
        guard !isBusy, pending == nil else { return }
        clearResult()
        notes = []
        sizes = [:]
        isLoading = true
        task = Task { await load() }
    }

    /// Keeps the sizes it knows, so that the list is whole again right after a change.
    private func load() async {
        isLoading = true
        defer { isLoading = false }
        let listed: [String]
        do {
            listed = try timeMachine.excluded()
            problem = nil
            hasLoaded = true
        } catch {
            problem = error
            (suggestions, exclusions, checked, selection) = ([:], [:], [], [])
            rebuild()
            return
        }
        suggestions = await timeMachine.suggestions(excluded: listed)
        exclusions = Dictionary(listed.map { ($0, timeMachine.status(ofExcluded: $0)) }, uniquingKeysWith: { first, _ in first })
        let shown = listed + suggestions.keys.sorted()
        // A folder whose check failed this time can no longer be picked, so it must not stay checked.
        checked.formIntersection(shown.filter { suggestions[$0] != .unknown })
        rebuild()

        var lastRebuild = ContinuousClock.now
        for await event in timeMachine.sizes(of: shown.filter { sizes.index(forKey: $0) == nil }, excluded: listed) {
            switch event {
            case .size(let path, let bytes): sizes.updateValue(bytes, forKey: path)
            case .note(let note): if !notes.contains(note) { notes.append(note) }
            }
            // Sorting on every size would stall the window.
            if ContinuousClock.now - lastRebuild > .milliseconds(300) {
                rebuild()
                lastRebuild = .now
            }
        }
        rebuild()
    }

    /// Rebuilds the table's rows from the statuses, the sizes, and the sort order.
    private func rebuild() {
        func row(_ path: String, _ status: BackupStatus) -> TimeMachineRow {
            TimeMachineRow(path: path, status: status, size: sizes[path])
        }
        // The id keeps rows that are equal in the sorted column in one order.
        let order = sortOrder + [KeyPathComparator(\.id)]
        suggested = suggestions.map(row).sorted(using: order)

        var single: [TimeMachineRow] = []
        for (folder, rows) in Dictionary(grouping: exclusions.map(row), by: { timeMachine.topFolder(of: $0.id) }) {
            if let folder, rows.count > 1 {
                single.append(TimeMachineRow(groupIn: folder, rows.sorted(using: order)))
            } else {
                single += rows
            }
        }
        excluded = single.sorted(using: order)
        excludedCount = exclusions.values.count { $0 == .excluded }
        excludedSize = excluded.reduce(0) { $0 + ($1.size ?? 0) }
        selection.formIntersection((suggested + excluded).flatMap { [$0.id] + $0.children.map(\.id) })
    }

    // MARK: Finder

    func revealSelection() {
        reveal(selection)
    }

    func reveal(_ ids: Set<TimeMachineRow.ID>) {
        let urls = paths(ids).filter { exclusions[$0] != .missing }.map { URL(filePath: $0) }
        if !urls.isEmpty { showInFinder(urls) }
    }
}
