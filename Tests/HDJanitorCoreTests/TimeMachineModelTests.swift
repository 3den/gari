import Foundation
import Testing
@testable import HDJanitor
@testable import HDJanitorCore

/// The Time Machine section's model, driven the way the controls drive it.
@MainActor
struct TimeMachineModelTests {
    let fixture: Fixture

    init() throws {
        fixture = try Fixture()
    }

    private func fake(_ excluded: String...) throws -> FakeTmutil {
        try FakeTmutil(settings: fixture.path("settings.plist"), excluded: Set(excluded.map(fixture.path)))
    }

    private func model(_ runner: FakeTmutil, folders: [String] = [], showInFinder: @escaping ([URL]) -> Void = { _ in }) -> TimeMachineModel {
        TimeMachineModel(timeMachine: TimeMachine(
            home: fixture.url(""), settings: runner.settings, folders: folders, locations: [], protected: ProtectedLocations(),
            runner: runner, settle: .zero), showInFinder: showInFinder)
    }

    private func loaded(_ runner: FakeTmutil, folders: [String] = []) async -> TimeMachineModel {
        let model = model(runner, folders: folders)
        model.loadIfNeeded()
        await model.task?.value
        return model
    }

    private func row(_ model: TimeMachineModel, _ relative: String) throws -> TimeMachineRow {
        try #require((model.suggested + model.excluded).flatMap { [$0] + $0.children }.first { $0.id == fixture.path(relative) })
    }

    private func names(_ rows: [TimeMachineRow]) -> [String] {
        rows.map { String($0.id.dropFirst(fixture.root.count + 1)) }
    }

    @Test func loadShowsBothGroupsLargestFirstWithTheExcludedTotal() async throws {
        try fixture.file("small/a", bytes: 10_000)
        try fixture.file("large/a", bytes: 900_000)
        let out = try fixture.file("out/a", bytes: 50_000)
        let more = try fixture.file("more/a", bytes: 90_000)

        let model = await loaded(try fake("out", "more", "gone"), folders: ["small", "large", "out"])

        #expect(names(model.suggested) == ["large", "small"])
        #expect(names(model.excluded) == ["more", "out", "gone"])
        #expect(model.excluded.map(\.status) == [.excluded, .excluded, .missing])
        #expect(model.excluded.last?.sizeText == "—")
        #expect(model.excludedCount == 2, "a folder that is gone is not counted")
        #expect(model.excludedSize == Fixture.allocated(out) + Fixture.allocated(more))
        #expect(model.checked.isEmpty)
        #expect(model.isBusy == false)
    }

    @Test func sortOrderAppliesToBothGroups() async throws {
        for (name, bytes) in [("b", 10_000), ("a", 90_000), ("y", 10_000), ("x", 90_000)] { try fixture.file(name + "/file", bytes: bytes) }
        let model = await loaded(try fake("x", "y"), folders: ["a", "b"])

        model.sortOrder = [KeyPathComparator(\TimeMachineRow.location, order: .reverse)]

        #expect(names(model.suggested) == ["b", "a"])
        #expect(names(model.excluded) == ["y", "x"])
    }

    @Test func deepExclusionsCollapseIntoOneRowPerTopLevelFolder() async throws {
        let deep = ["Code/a/node_modules", "Code/b/c/node_modules", "Code/b/venv"]
        var total: Int64 = 0
        for folder in deep { total += Fixture.allocated(try fixture.file(folder + "/file", bytes: 50_000)) }
        for folder in ["Library/Caches", "Other/one/deep"] { try fixture.file(folder + "/file", bytes: 1000) }

        let model = await loaded(try fake("Code/a/node_modules", "Code/b/c/node_modules", "Code/b/venv", "Library/Caches", "Other/one/deep"))

        let group = try #require(model.excluded.first { !$0.children.isEmpty })
        #expect(model.excluded.count == 3, "a deep folder alone in its top-level folder keeps its own row")
        #expect(Set(names(group.children)) == Set(deep))
        #expect(group.location.hasPrefix("3 folders inside "))
        #expect(group.size == total)

        model[isChecked: group.paths] = true
        #expect(Set(names(model.checkedExclusions)) == Set(deep))
        model[isChecked: [fixture.path(deep[0])]] = false
        #expect(model[isChecked: group.paths] == false)
        #expect(model.checkedExclusions.count == 2)
    }

    @Test func excludingMovesTheCheckedSuggestionsAndClearsTheirCheckboxes() async throws {
        for folder in ["a", "b", "c"] { try fixture.file(folder + "/file") }
        let runner = try fake("c")
        let model = await loaded(runner, folders: ["a", "b"])
        #expect(model.canExcludeChecked == false)

        model[isChecked: [fixture.path("a")]] = true
        model[isChecked: [fixture.path("c")]] = true
        #expect(names(model.checkedSuggestions) == ["a"])
        model.excludeChecked()
        #expect(model.pending == PendingChange(change: .exclude, paths: [fixture.path("a")]))
        #expect(runner.passwords.isEmpty, "nothing runs before the password is given")
        model.confirm(password: "secret")
        #expect(model.isApplying)
        model.cancelPending()
        #expect(model.pending != nil, "a change that runs cannot be cancelled")
        await model.task?.value

        #expect(model.pending == nil)
        #expect(runner.passwords == ["secret"])

        #expect(runner.elevated == [["addexclusion", "-p", fixture.path("a")]])
        #expect(names(model.suggested) == ["b"])
        #expect(Set(names(model.excluded)) == ["a", "c"])
        #expect(model.result == "Excluded 1 folder.")
        #expect(model.checked == [fixture.path("c")], "what was not part of the change stays checked")
        #expect(model.excludedCount == 2)
    }

    @Test func removingTurnsAnExclusionBackIntoASuggestion() async throws {
        for folder in ["a", "b"] { try fixture.file(folder + "/file") }
        let runner = try fake("a", "b")
        let model = await loaded(runner, folders: ["a", "b"])
        #expect(model.suggested.isEmpty)

        model[isChecked: [fixture.path("a")]] = true
        #expect(model.canExcludeChecked == false)
        model.includeChecked()
        model.confirm(password: "secret")
        await model.task?.value

        #expect(runner.elevated == [["removeexclusion", "-p", fixture.path("a")]])
        #expect(names(model.suggested) == ["a"])
        #expect(names(model.excluded) == ["b"])
        #expect(model.result == "Removed 1 exclusion.")
    }

    @Test func unknownStatusCannotBePickedOrExcluded() async throws {
        try fixture.file("a/file")
        let runner = try fake()
        runner.state.withLock { $0.statusAnswer = CommandResult(status: 1, output: "") }
        let model = await loaded(runner, folders: ["a"])
        let row = try row(model, "a")

        #expect(row.status == .unknown)
        #expect(model.canCheck(row) == false)
        #expect(model.canExclude([row.id]) == false)
        model.selection = [row.id]
        model.toggleSelection()
        #expect(model.checked.isEmpty)
        model.exclude([row.id])
        #expect(model.pending == nil)
    }

    @Test func folderWhoseStatusTurnsUnknownIsNoLongerChecked() async throws {
        for folder in ["a", "b"] { try fixture.file(folder + "/file") }
        let runner = try fake("b")
        let model = await loaded(runner, folders: ["a"])
        model[isChecked: [fixture.path("a"), fixture.path("b")]] = true

        runner.state.withLock { $0.statusAnswer = CommandResult(status: 1, output: "") }
        model.refresh()
        await model.task?.value

        #expect(model.checked == [fixture.path("b")], "an exclusion does not depend on the check")
        #expect(model.canExcludeChecked == false)
    }

    @Test func spaceChecksTheHighlightedRowsThenUnchecksThem() async throws {
        for folder in ["a", "b", "c"] { try fixture.file(folder + "/file") }
        let model = await loaded(try fake("c"), folders: ["a", "b"])
        model[isChecked: [fixture.path("a")]] = true
        model.selection = [fixture.path("a"), fixture.path("c")]

        model.toggleSelection()
        #expect(model.checked == [fixture.path("a"), fixture.path("c")])
        model.toggleSelection()
        #expect(model.checked.isEmpty)
    }

    @Test func contextMenuActsOnTheClickedRowsOnly() async throws {
        for folder in ["a", "b", "c"] { try fixture.file(folder + "/file") }
        let runner = try fake("c")
        let model = await loaded(runner, folders: ["a", "b"])
        model[isChecked: [fixture.path("a")]] = true
        #expect(model.canExclude([fixture.path("c")]) == false)
        #expect(model.canInclude([fixture.path("b")]) == false)

        model.exclude([fixture.path("b"), fixture.path("c")])
        model.confirm(password: "secret")
        await model.task?.value
        model.include([fixture.path("c")])
        model.confirm(password: "secret")
        await model.task?.value

        #expect(runner.elevated == [["addexclusion", "-p", fixture.path("b")], ["removeexclusion", "-p", fixture.path("c")]])
        #expect(model.checked == [fixture.path("a")])
    }

    @Test func cancelledSheetKeepsTheSelectionAndSaysNothing() async throws {
        try fixture.file("a/file")
        let runner = try fake()
        let model = await loaded(runner, folders: ["a"])

        model[isChecked: [fixture.path("a")]] = true
        model.excludeChecked()
        model.cancelPending()
        model.confirm(password: "secret")

        #expect(model.pending == nil)
        #expect(runner.passwords.isEmpty, "a cancelled change cannot be confirmed afterwards")
        #expect(model.checked == [fixture.path("a")])
        #expect(model.result == nil)
        #expect(model.failures.isEmpty)
        #expect(model.isBusy == false)
    }

    @Test func wrongPasswordKeepsTheSheetOpenForAnotherTry() async throws {
        try fixture.file("a/file")
        let runner = try fake()
        runner.state.withLock { $0.rightPassword = "right" }
        let model = await loaded(runner, folders: ["a"])
        model[isChecked: [fixture.path("a")]] = true
        model.excludeChecked()
        let pending = model.pending

        model.confirm(password: "wrong")
        await model.task?.value

        #expect(model.isWrongPassword)
        #expect(model.pending == pending)
        #expect(model.checked == [fixture.path("a")])
        #expect(model.result == nil && model.failures.isEmpty)
        #expect(names(model.suggested) == ["a"])

        model.confirm(password: "right")
        #expect(model.isWrongPassword == false, "the message goes while the next try runs")
        await model.task?.value

        #expect(model.pending == nil)
        #expect(runner.passwords == ["wrong", "right"])
        #expect(names(model.excluded) == ["a"])
    }

    @Test func emptyPasswordRunsNothing() async throws {
        try fixture.file("a/file")
        let runner = try fake()
        let model = await loaded(runner, folders: ["a"])
        model[isChecked: [fixture.path("a")]] = true
        model.excludeChecked()

        model.confirm(password: "")

        #expect(model.isApplying == false)
        #expect(model.pending != nil)
        #expect(runner.passwords.isEmpty)
    }

    @Test func nothingElseStartsWhileTheSheetIsOpen() async throws {
        for folder in ["a", "b"] { try fixture.file(folder + "/file") }
        let runner = try fake("b")
        let model = await loaded(runner, folders: ["a"])
        model[isChecked: [fixture.path("a"), fixture.path("b")]] = true
        model.excludeChecked()
        let pending = model.pending
        let loading = model.task

        model.includeChecked()
        model.refresh()

        #expect(model.pending == pending)
        #expect(model.task == loading)
        #expect(model.isBusy == false)
    }

    @Test(arguments: [
        (ExclusionChange.exclude, ["/a b"], "Exclude /a b from Time Machine backups?"),
        (.exclude, ["/a", "/b"], "Exclude 2 folders from Time Machine backups?"),
        (.include, ["/a"], "Let Time Machine back up /a again?"),
        (.exclude, ["/a\u{202e}b"], "Exclude /a\\u{202e}b from Time Machine backups?"),
    ])
    func sheetSaysWhatWillChange(change: ExclusionChange, paths: [String], title: String) {
        #expect(PendingChange(change: change, paths: paths).title == title)
    }

    @Test func failureIsShownAndKeepsItsCheckbox() async throws {
        for folder in ["a", "b"] { try fixture.file(folder + "/file") }
        let runner = try fake()
        let stuck = fixture.path("b")
        runner.state.withLock { $0.stuck = [stuck] }
        let model = await loaded(runner, folders: ["a", "b"])

        model[isChecked: [fixture.path("a"), stuck]] = true
        model.excludeChecked()
        model.confirm(password: "secret")
        await model.task?.value

        #expect(model.result == "Excluded 1 folder.")
        #expect(model.failures.map(\.reason) == ["Time Machine still backs it up"])
        #expect(model.checked == [stuck])

        model.refresh()
        #expect(model.failures.isEmpty, "a refresh clears the last result")
        #expect(model.result == nil)
        await model.task?.value
    }

    @Test func missingAccessDuringAChangeRaisesOneAlert() async throws {
        try fixture.file("a/file")
        let runner = try fake()
        runner.state.withLock { $0.answer = CommandResult(status: 1, output: "tmutil: addexclusion requires Full Disk Access privileges.") }
        let model = await loaded(runner, folders: ["a"])

        model[isChecked: [fixture.path("a")]] = true
        model.excludeChecked()
        model.confirm(password: "secret")
        await model.task?.value

        #expect(model.isShowingAccessAlert)
        #expect(runner.elevated.count == 1)
    }

    @Test func refusedListShowsWhyAndOffersNoChange() async throws {
        try fixture.file("a/file")
        let runner = try fake("a")
        let model = await loaded(runner, folders: ["a"])
        model[isChecked: [fixture.path("a")]] = true

        chmod(runner.settings, 0o000)
        model.refresh()
        await model.task?.value

        #expect(model.problem == .noAccess)
        #expect(model.excluded.isEmpty && model.suggested.isEmpty)
        #expect(model.canIncludeChecked == false && model.canExcludeChecked == false)
        #expect(model.excludedSize == 0)

        chmod(runner.settings, 0o600)
        model.refresh()
        await model.task?.value
        #expect(model.problem == nil)
        #expect(names(model.excluded) == ["a"])
        #expect(model.checked.isEmpty)
    }

    @Test func nothingCanBeCheckedOrChangedWhileLoading() async throws {
        try fixture.file("a/file")
        let model = await loaded(try fake(), folders: ["a"])
        let row = try row(model, "a")
        #expect(model.canCheck(row))

        model[isChecked: row.paths] = true
        model.refresh()

        #expect(model.isBusy)
        #expect(model.canCheck(row) == false)
        #expect(model.canExcludeChecked == false)
        await model.task?.value
        #expect(model.canExcludeChecked, "a refresh keeps what was checked")
    }

    @Test func loadIfNeededReadsOnce() async throws {
        let model = await loaded(try fake())
        let first = model.task

        model.loadIfNeeded()

        #expect(model.task == first)
    }

    @Test func revealShowsFoldersThatAreThere() async throws {
        for folder in ["Code/a/x", "Code/b/x"] { try fixture.file(folder + "/file") }
        var shown: [[URL]] = []
        let model = model(try fake("Code/a/x", "Code/b/x", "Code/c/gone"), showInFinder: { shown.append($0) })
        model.loadIfNeeded()
        await model.task?.value

        model.reveal(["group:" + fixture.path("Code"), fixture.path("Code/a/x")])
        model.reveal([fixture.path("Code/c/gone")])

        #expect(shown.map { $0.map(\.lastPathComponent) } == [["x", "x"]])
    }
}
