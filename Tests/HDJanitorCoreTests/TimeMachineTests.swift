import Foundation
import Testing
@testable import HDJanitorCore

struct TimeMachineTests {
    let fixture: Fixture

    init() throws {
        fixture = try Fixture()
    }

    private var settings: String { fixture.path("settings.plist") }

    private func timeMachine(_ runner: any TmutilRunner, folders: [String] = [], locations: [CacheLocation] = [],
                             protected: ProtectedLocations = ProtectedLocations()) -> TimeMachine {
        TimeMachine(home: fixture.url(""), settings: settings, folders: folders, locations: locations,
                    protected: protected, runner: runner, settle: .zero)
    }

    private func fake(_ excluded: String...) throws -> FakeTmutil {
        try FakeTmutil(settings: settings, excluded: Set(excluded.map(fixture.path)))
    }

    // MARK: The list

    @Test func listHoldsEachEntryOnce() throws {
        let runner = try fake()
        let home = NSHomeDirectory()
        try fixture.plist("settings.plist", ["SkipPaths": ["/a b", "/c/", "~/Movies", "/a b", "/"]])

        #expect(try timeMachine(runner).excluded() == ["/a b", "/c", home + "/Movies", "/"])
    }

    @Test func missingSettingsFileIsAnEmptyList() throws {
        let runner = try fake()
        try FileManager.default.removeItem(atPath: settings)

        #expect(try timeMachine(runner).excluded().isEmpty)
    }

    @Test func settingsWithoutExclusionsAreAnEmptyList() throws {
        let runner = try fake()
        try fixture.plist("settings.plist", ["AutoBackup": true])

        #expect(try timeMachine(runner).excluded().isEmpty)
    }

    @Test func refusedReadIsReportedAsMissingAccess() throws {
        let runner = try fake("a")
        chmod(settings, 0o000)

        #expect(throws: ExclusionListError.noAccess) { try timeMachine(runner).excluded() }
    }

    @Test func settingsOfAnotherKindAreUnreadable() throws {
        let runner = try fake()

        try fixture.file("settings.plist", bytes: 100)
        #expect(throws: ExclusionListError.unreadable) { try timeMachine(runner).excluded() }

        try fixture.plist("settings.plist", ["SkipPaths": "not a list"])
        #expect(throws: ExclusionListError.unreadable) { try timeMachine(runner).excluded() }

        try fixture.file("settings.plist", bytes: (4 << 20) + 1)
        #expect(throws: ExclusionListError.unreadable) { try timeMachine(runner).excluded() }
    }

    @Test func excludedPathWithNothingThereIsMissing() throws {
        let runner = try fake()
        try fixture.folder("here")

        #expect(timeMachine(runner).status(ofExcluded: fixture.path("here")) == .excluded)
        #expect(timeMachine(runner).status(ofExcluded: fixture.path("gone")) == .missing)
        #expect(timeMachine(runner).status(ofExcluded: fixture.path("gone/inside")) == .missing)
    }

    // MARK: Status

    @Test func statusIsWhatTmutilSays() async throws {
        let runner = try fake("out")
        try fixture.folder("out/inside")
        try fixture.folder("in")

        let statuses = await timeMachine(runner).statuses(of: ["out", "out/inside", "in", "missing"].map(fixture.path))

        #expect(statuses == [
            fixture.path("out"): .excluded, fixture.path("out/inside"): .excluded,
            fixture.path("in"): .included, fixture.path("missing"): .unknown,
        ])
    }

    @Test(arguments: [
        CommandResult(status: 1, output: "[Excluded]  /a\n"),
        CommandResult(status: -1, output: ""),
        CommandResult(status: 0, output: ""),
        CommandResult(status: 0, output: "[Excluded]  /a/b\n[Excluded]  /\n"),
        CommandResult(status: 0, output: "[UNKNOWN]   /a\n"),
        CommandResult(status: 0, output: "Excluded /a\n"),
    ])
    func failedCheckIsNeverExcluded(answer: CommandResult) async throws {
        let runner = try fake()
        runner.state.withLock { $0.statusAnswer = answer }

        #expect(await timeMachine(runner).statuses(of: ["/a"]) == ["/a": .unknown])
    }

    @Test func statusOfManyPathsIsReadInBatches() async throws {
        let runner = try fake("f7", "f249")
        let paths = try (0..<250).map { try fixture.folder("f\($0)") }

        let statuses = await timeMachine(runner).statuses(of: paths)

        #expect(statuses.count == 250)
        #expect(Set(statuses.filter { $0.value == .excluded }.keys) == [fixture.path("f7"), fixture.path("f249")])
        #expect(statuses.values.contains(.unknown) == false)
    }

    @Test func statusOfAPathWithAControlCharacterIsUnknown() async throws {
        let path = try fixture.folder("a\n[Excluded]  b")
        let runner = try fake("a\n[Excluded]  b")

        #expect(await timeMachine(runner).statuses(of: [path]) == [path: .unknown])
    }

    // MARK: Suggestions

    private func suggested(_ runner: FakeTmutil, folders: [String] = [], locations: [CacheLocation] = []) async throws -> [String: BackupStatus] {
        let timeMachine = timeMachine(runner, folders: folders, locations: locations)
        let found = try await timeMachine.suggestions(excluded: timeMachine.excluded())
        return Dictionary(uniqueKeysWithValues: found.map { (String($0.key.dropFirst(fixture.root.count + 1)), $0.value) })
    }

    @Test func suggestionsComeFromBothTablesOnceAndOutermost() async throws {
        for folder in ["npm/_cacache", "caches/pip", "logs"] { try fixture.folder(folder) }
        try fixture.file("plainfile")

        let found = try await suggested(
            fake(), folders: ["npm", "caches", "plainfile", "missing"],
            locations: [CacheLocation("npm/_cacache", ""), CacheLocation("caches", "", eachEntry: true), CacheLocation("caches/pip", ""),
                        CacheLocation("logs", "", eachEntry: true), CacheLocation("gone", "")])

        #expect(found == ["npm": .included, "caches": .included, "logs": .included])
    }

    @Test func excludedFolderAndWhatLiesInsideOneAreNotSuggested() async throws {
        for folder in ["out", "parent/inside", "builtin", "in/out"] { try fixture.folder(folder) }
        let runner = try fake("out", "parent", "in/out")
        let builtIn = fixture.path("builtin")
        runner.state.withLock { $0.builtIn = [builtIn] }

        let found = try await suggested(runner, folders: ["out", "parent/inside", "builtin", "in"])

        #expect(found == ["in": .included])
    }

    @Test func excludedFolderIsNotSuggestedEvenWhenTheCheckFails() async throws {
        for folder in ["out", "in"] { try fixture.folder(folder) }
        let runner = try fake("out")
        runner.state.withLock { $0.statusAnswer = CommandResult(status: 1, output: "") }

        #expect(try await suggested(runner, folders: ["out", "in"]) == ["in": .unknown])
    }

    @Test func linkAndFolderBehindALinkAreNotSuggested() async throws {
        try fixture.folder("real/inside")
        try FileManager.default.createSymbolicLink(atPath: fixture.path("link"), withDestinationPath: fixture.path("real"))

        #expect(try await suggested(fake(), folders: ["link", "link/inside"]).isEmpty)
    }

    @Test func perUserCacheFolderIsNotSuggested() async throws {
        let cache = try #require(CacheLocation.darwinUserCacheFolder())

        let found = await timeMachine(try fake(), locations: [CacheLocation(cache, "", eachEntry: true)]).suggestions(excluded: [])

        #expect(found.isEmpty)
    }

    /// Nothing in the shipped tables may be, hold, or lie in a place with the owner's own files.
    @Test func noSuggestionIsPersonal() {
        let home = "/Users/someone"
        let personal = ProtectedLocations.personalFolders + [
            "Code", "Projects", "Developer", "src", "Applications", ".local", ".ssh", ".gnupg", ".config", ".ollama/id_ed25519",
            ".cursor/plans", ".cursor/projects", ".vscode/argv.json", ".cargo/credentials.toml", ".gradle/gradle.properties", ".npmrc",
            ".pyenv/version", ".rustup/settings.toml", ".nvm/alias", ".bun/bin",
            "Library/Mobile Documents", "Library/CloudStorage", "Library/Application Support", "Library/Containers",
            "Library/Group Containers", "Library/Preferences", "Library/Keychains", "Library/Mail", "Library/Messages",
            "Library/Developer/Xcode/Archives", "Library/Developer/Xcode/UserData", "Library/Developer/CoreSimulator/Devices",
            "/Applications", "/System", "/Users/Shared", "/Library/Application Support", "/opt/homebrew/etc", "/opt/homebrew/var",
        ]
        let shipped = backupFolders + CacheLocation.standard().map(\.path)

        for path in shipped.resolved(home: home) {
            #expect(path != home && path != home + "/Library" && path != "/")
            for place in personal.resolved(home: home) {
                #expect(!isInside(path, place) && !isInside(place, path), "\(path) and \(place)")
            }
        }
    }

    @Test(arguments: [
        ("a", nil), ("a/b", nil), ("a/b/c", "a"), ("a/b/c/d", "a"),
    ] as [(String, String?)])
    func deepPathInTheHomeFolderHasATopFolder(path: String, top: String?) throws {
        #expect(timeMachine(try fake()).topFolder(of: fixture.path(path)) == top.map(fixture.path))
    }

    @Test func deepPathOutsideTheHomeFolderHasATopFolder() throws {
        let timeMachine = timeMachine(try fake())

        #expect(timeMachine.topFolder(of: "/Library/Caches") == nil)
        #expect(timeMachine.topFolder(of: "/opt/homebrew/Cellar") == "/opt")
        #expect(timeMachine.topFolder(of: "/") == nil)
    }

    @Test func outermostDropsRepeatsAndWhatLiesInside() {
        #expect(outermost(["/a/b", "/ab", "/a", "/ab", "/a/b/c"]) == ["/ab", "/a"])
        #expect(outermost(["/", "/a"]) == ["/"])
        #expect(outermost([]).isEmpty)
    }

    // MARK: Sizes

    @Test func sizesAddUpWithoutExcludedFoldersInside() async throws {
        let own = try fixture.file("outer/own.bin", bytes: 50_000)
        let nested = try fixture.file("outer/nested/deep.bin", bytes: 90_000)
        let runner = try fake("outer", "outer/nested")
        let paths = ["outer", "outer/nested", "gone"].map(fixture.path)

        var sizes: [String: Int64?] = [:]
        for await event in timeMachine(runner).sizes(of: paths, excluded: paths) {
            if case .size(let path, let bytes) = event { sizes[path] = bytes }
        }

        #expect(sizes == [paths[0]: Fixture.allocated(own), paths[1]: Fixture.allocated(nested), paths[2]: nil])
    }

    @Test func neverEnteredLocationIsNotMeasured() async throws {
        try fixture.file("closed/inside/a.bin")
        let open = try fixture.file("open/a.bin")
        try fixture.file("open/closed/a.bin")
        let timeMachine = timeMachine(try fake(), protected: ProtectedLocations(neverEntered: [fixture.path("closed"), fixture.path("open/closed")]))
        let paths = ["closed/inside", "open"].map(fixture.path)

        var sizes: [String: Int64?] = [:]
        for await event in timeMachine.sizes(of: paths, excluded: []) {
            if case .size(let path, let bytes) = event { sizes[path] = bytes }
        }

        #expect(sizes == [paths[0]: nil, paths[1]: Fixture.allocated(open)])
    }

    @Test func unreadableFolderIsNoted() async throws {
        let locked = try fixture.folder("outer/locked")
        chmod(locked, 0o000)

        var notes: [ScanNote] = []
        for await event in timeMachine(try fake()).sizes(of: [fixture.path("outer")], excluded: []) {
            if case .note(let note) = event { notes.append(note) }
        }

        #expect(notes.map { $0.location.path(percentEncoded: false) }.map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 } == [locked])
    }

    // MARK: Applying

    @Test func batchIsOneElevatedCallWithExactArguments() async throws {
        let paths = try ["a", "b"].map(fixture.folder)
        let runner = try fake()

        let added = await timeMachine(runner).apply(.exclude, to: paths, password: "secret")
        #expect(runner.elevated == [["addexclusion", "-p"] + paths])
        #expect(added == ExclusionOutcome(changed: paths))
        #expect(try Set(timeMachine(runner).excluded()) == Set(paths))

        let removed = await timeMachine(runner).apply(.include, to: paths, password: "secret")
        #expect(runner.elevated.last == ["removeexclusion", "-p"] + paths)
        #expect(removed == ExclusionOutcome(changed: paths))
        #expect(try timeMachine(runner).excluded().isEmpty)
    }

    @Test func awkwardPathIsOneUnchangedArgument() async throws {
        let path = try fixture.folder("it's \"a\" $(touch x) `id` \\ ; & -p é")
        let runner = try fake()

        let outcome = await timeMachine(runner).apply(.exclude, to: [path], password: "secret")

        #expect(runner.elevated == [["addexclusion", "-p", path]])
        #expect(outcome.changed == [path])
    }

    @Test(arguments: ["/a\nb", "/a\tb", "/a\u{0}b", "/a\u{7f}", "/a\u{85}", "relative", "-p", ""])
    func rejectedPathNeverReachesTmutil(path: String) async throws {
        let good = try fixture.folder("good")
        let runner = try fake()

        let alone = await timeMachine(runner).apply(.exclude, to: [path], password: "secret")
        #expect(runner.passwords.isEmpty, "no command is left to run")
        #expect(alone.failures.count == 1)
        #expect(alone.changed.isEmpty)

        let mixed = await timeMachine(runner).apply(.exclude, to: [path, good], password: "secret")
        #expect(runner.elevated == [["addexclusion", "-p", good]])
        #expect(mixed.changed == [good])
        #expect(mixed.failures.count == 1)
    }

    @Test func statusDecidesWhatChangedAndNotTheExitStatus() async throws {
        let paths = try ["a", "b"].map(fixture.folder)
        let runner = try fake()
        runner.state.withLock { $0.stuck = [paths[1]] }

        let outcome = await timeMachine(runner).apply(.exclude, to: paths, password: "secret")

        #expect(outcome.changed == [paths[0]])
        #expect(outcome.failures.map(\.reason) == ["Time Machine still backs it up"])
    }

    @Test func failedCheckAfterApplyingIsNotSuccess() async throws {
        let path = try fixture.folder("a")
        let runner = try fake()
        runner.state.withLock { $0.statusAnswer = CommandResult(status: 1, output: "") }

        let outcome = await timeMachine(runner).apply(.exclude, to: [path], password: "secret")

        #expect(outcome.changed.isEmpty)
        #expect(outcome.failures.map(\.reason) == ["Its status could not be checked"])
    }

    @Test func passwordGoesToTheElevatedCallOnly() async throws {
        let path = try fixture.folder("a")
        let runner = try fake()

        _ = await timeMachine(runner).apply(.exclude, to: [path], password: "s3cret")

        #expect(runner.passwords == ["s3cret"], "the status checks get none")
    }

    @Test func wrongPasswordChangesNothingAndIsNotAFailure() async throws {
        let path = try fixture.folder("a")
        let runner = try fake()
        runner.state.withLock { $0.rightPassword = "right" }

        let outcome = await timeMachine(runner).apply(.exclude, to: [path], password: "wrong")

        #expect(outcome == ExclusionOutcome(isWrongPassword: true))
        #expect(runner.elevated.isEmpty)
        #expect(try timeMachine(runner).excluded().isEmpty)
    }

    @Test func failureReasonIsTmutilsLineAndNotANoticeOfSudo() async throws {
        let path = try fixture.folder("a")
        let runner = try fake()
        runner.state.withLock { $0.answer = CommandResult(status: 1, output: "sudo: a notice\ntmutil: it failed\nmore\n") }

        let outcome = await timeMachine(runner).apply(.exclude, to: [path], password: "secret")

        #expect(outcome.failures.map(\.reason) == ["tmutil: it failed"])
        #expect(outcome.isWrongPassword == false)
    }

    @Test func missingFullDiskAccessIsReportedOnceAndNotRetried() async throws {
        let path = try fixture.folder("a")
        let runner = try fake()
        runner.state.withLock {
            $0.answer = CommandResult(status: 1, output: "tmutil: addexclusion requires Full Disk Access privileges.\nTo allow this…")
        }

        let outcome = await timeMachine(runner).apply(.exclude, to: [path], password: "secret")

        #expect(outcome.needsFullDiskAccess)
        #expect(outcome.failures.map(\.reason) == ["tmutil: addexclusion requires Full Disk Access privileges."])
        #expect(runner.elevated.count == 1)
    }

    @Test func removedFolderThatStaysExcludedIsExplained() async throws {
        let path = try fixture.folder("a")
        let runner = try fake("a")
        runner.state.withLock { $0.builtIn = [path] }

        let outcome = await timeMachine(runner).apply(.include, to: [path], password: "secret")

        #expect(outcome.changed == [path])
        #expect(outcome.failures.isEmpty)
        #expect(outcome.stillExcluded.count == 1)
    }

    @Test func exclusionOfAMissingFolderCanBeRemoved() async throws {
        let runner = try fake("gone")

        let outcome = await timeMachine(runner).apply(.include, to: [fixture.path("gone")], password: "secret")

        #expect(outcome == ExclusionOutcome(changed: [fixture.path("gone")]))
    }

    @Test func exclusionThatStaysOnTheListIsAFailure() async throws {
        let path = try fixture.folder("a")
        let runner = try fake("a")
        runner.state.withLock { $0.stuck = [path] }

        let outcome = await timeMachine(runner).apply(.include, to: [path], password: "secret")

        #expect(outcome.changed.isEmpty)
        #expect(outcome.failures.map(\.reason) == ["Time Machine still excludes it"])
    }

    // MARK: The process

    @Test func processGetsEachArgumentAsIs() async {
        let arguments = ["%s|", "a b", "$(id)", "it's", "-x", "é\u{301}"]

        let result = await runProcess(URL(filePath: "/usr/bin/printf"), arguments)

        #expect(result == CommandResult(status: 0, output: "a b|$(id)|it's|-x|é\u{301}|"))
    }

    @Test func processErrorTextIsKeptOnlyOnRequest() async {
        let shell = URL(filePath: "/bin/sh")
        let arguments = ["-c", "echo out; echo err >&2; exit 7"]

        #expect(await runProcess(shell, arguments) == CommandResult(status: 7, output: "out\n"))
        #expect(await runProcess(shell, arguments, withErrors: true) == CommandResult(status: 7, output: "out\nerr\n"))
        #expect(await runProcess(URL(filePath: "/missing"), []).status < 0)
    }
}
